import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../domain/models/app_update.dart';
import 'app_info_service.dart';
import 'local_storage_service.dart';

/// Checks GitHub Releases for newer app versions with local throttling and
/// per-version ignore support.
class AppUpdateService {
  static final Uri latestReleaseApiUri = Uri.parse(
    'https://api.github.com/repos/realtvop/OpenZher/releases/latest',
  );
  static final Uri fallbackReleasesUri = Uri.parse(
    'https://github.com/realtvop/OpenZher/releases',
  );
  static const Duration autoCheckInterval = Duration(hours: 24);
  static const Duration requestTimeout = Duration(seconds: 6);

  final LocalStorageService _storage;
  AppVersion _currentVersion;
  final Future<AppVersion> Function()? _currentVersionLoader;
  late final Future<AppVersion> _currentVersionFuture = _loadCurrentVersion();
  final http.Client _httpClient;
  final bool _ownsHttpClient;
  final DateTime Function() _clock;

  AppUpdateService({
    required LocalStorageService storage,
    AppVersion? currentVersion,
    Future<AppVersion> Function()? currentVersionLoader,
    http.Client? httpClient,
    DateTime Function()? clock,
  }) : _storage = storage,
       _currentVersion = currentVersion ?? AppVersion.unknown,
       _currentVersionLoader = currentVersion == null
           ? currentVersionLoader ?? AppInfoService.load
           : null,
       _httpClient = httpClient ?? http.Client(),
       _ownsHttpClient = httpClient == null,
       _clock = clock ?? DateTime.now;

  AppVersion get currentVersion => _currentVersion;

  Future<AppVersion> loadCurrentVersion() => _currentVersionFuture;

  Future<AppVersion> _loadCurrentVersion() async {
    try {
      return _currentVersion =
          await _currentVersionLoader?.call() ?? _currentVersion;
    } catch (_) {
      return AppVersion.unknown;
    }
  }

  /// Silently checks for a newer release, respecting the 24-hour cooldown and
  /// ignored release tag. Returns `null` on failure or when nothing applies.
  Future<AppReleaseInfo?> checkForUpdateSilently() async {
    final now = _clock().toUtc();
    final lastCheckedAt = _storage.getUpdateLastCheckedAt();
    if (lastCheckedAt != null &&
        now.difference(lastCheckedAt) < autoCheckInterval) {
      return null;
    }

    final currentSemantic = (await loadCurrentVersion()).semanticVersion;
    if (currentSemantic == null) return null;

    final outcome = await _fetchLatestRelease();
    final release = outcome.release;
    if (release == null) return null;

    await _storage.saveUpdateLastCheckedAt(now);
    if (!release.version.isNewerThan(currentSemantic)) return null;

    final ignoredTag = _storage.getIgnoredUpdateTag();
    if (_normalizeTag(ignoredTag) == _normalizeTag(release.tagName)) {
      return null;
    }
    return release;
  }

  /// Manually checks for updates, bypassing the 24-hour cooldown and ignored
  /// tag filter.
  Future<UpdateCheckResult> checkForUpdateManually() async {
    final currentSemantic = (await loadCurrentVersion()).semanticVersion;
    if (currentSemantic == null) {
      return const UpdateCheckResult.failed('无法获取当前应用版本');
    }

    final outcome = await _fetchLatestRelease();
    if (outcome.errorMessage != null) {
      return UpdateCheckResult.failed(outcome.errorMessage!);
    }

    final release = outcome.release;
    if (release == null) {
      return const UpdateCheckResult.failed('检查更新失败');
    }

    await _storage.saveUpdateLastCheckedAt(_clock().toUtc());
    if (release.version.isNewerThan(currentSemantic)) {
      return UpdateCheckResult.updateAvailable(release);
    }
    return const UpdateCheckResult.upToDate();
  }

  Future<void> ignoreRelease(AppReleaseInfo release) {
    return _storage.saveIgnoredUpdateTag(release.tagName);
  }

  void dispose() {
    if (_ownsHttpClient) {
      _httpClient.close();
    }
  }

  Future<_FetchOutcome> _fetchLatestRelease() async {
    try {
      final userAgentVersion = currentVersion.isKnown
          ? currentVersion.versionName.trim()
          : 'unknown';
      final response = await _httpClient
          .get(
            latestReleaseApiUri,
            headers: {
              'Accept': 'application/vnd.github+json',
              'User-Agent': 'OpenZher/$userAgentVersion',
            },
          )
          .timeout(requestTimeout);

      if (response.statusCode == 404) {
        return const _FetchOutcome.error('暂未发布正式版本');
      }
      if (response.statusCode == 403 || response.statusCode == 429) {
        return const _FetchOutcome.error('请求过于频繁，请稍后重试');
      }
      if (response.statusCode != 200) {
        return const _FetchOutcome.error('检查更新失败');
      }

      final decoded = jsonDecode(response.body);
      if (decoded is! Map) {
        return const _FetchOutcome.error('版本信息格式异常');
      }

      final isDraft = decoded['draft'] == true;
      final isPrerelease = decoded['prerelease'] == true;
      if (isDraft || isPrerelease) {
        return const _FetchOutcome.error('暂未发布正式版本');
      }

      final tagName = decoded['tag_name']?.toString().trim() ?? '';
      final parsedVersion = SemanticVersion.tryParse(tagName);
      if (tagName.isEmpty || parsedVersion == null) {
        return const _FetchOutcome.error('版本信息格式异常');
      }

      final releaseUri = _parseReleaseUri(decoded['html_url']?.toString());
      return _FetchOutcome.release(
        AppReleaseInfo(
          tagName: tagName,
          version: parsedVersion,
          releaseUri: releaseUri,
        ),
      );
    } on TimeoutException {
      return const _FetchOutcome.error('检查更新超时，请稍后重试');
    } catch (_) {
      return const _FetchOutcome.error('检查更新失败');
    }
  }

  static Uri _parseReleaseUri(String? rawUrl) {
    final trimmed = rawUrl?.trim();
    if (trimmed == null || trimmed.isEmpty) return fallbackReleasesUri;
    final parsed = Uri.tryParse(trimmed);
    if (parsed == null) return fallbackReleasesUri;
    final isHttp = parsed.scheme == 'http' || parsed.scheme == 'https';
    if (!isHttp || parsed.host.isEmpty) return fallbackReleasesUri;
    return parsed;
  }

  static String? _normalizeTag(String? tagName) {
    final trimmed = tagName?.trim().toLowerCase();
    if (trimmed == null || trimmed.isEmpty) return null;
    return trimmed.startsWith('v') ? trimmed.substring(1) : trimmed;
  }
}

class _FetchOutcome {
  final AppReleaseInfo? release;
  final String? errorMessage;

  const _FetchOutcome.release(this.release) : errorMessage = null;

  const _FetchOutcome.error(this.errorMessage) : release = null;
}
