import 'dart:convert';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/models/access_device.dart';
import '../../domain/models/auto_unlock_settings.dart';
import '../../domain/models/cloud_sync.dart';
import '../../domain/models/house_info.dart';
import '../models/access_metadata_cache.dart';
import '../models/api_models.dart';

class LocalStorageService {
  static const String _keyUserUuid = 'user_uuid';
  static const String _keyUserToken = 'user_token';
  static const String _keyV1Token = 'user_v1_token';
  static const String _keyUserMobile = 'user_mobile';
  static const String _keyUserNickname = 'user_nickname';
  static const String _keyProjectCode = 'current_project_code';
  static const String _keyStreetCode = 'current_street_code';
  static const String _keyCookies = 'http_cookie_jar';
  static const String _keyCloudSyncConfig = 'cloud_sync_config_v1';
  static const String _keySharedDeviceProfile = 'cloud_shared_device_profile_v1';
  static const String _keyAccessMetadata = 'access_metadata_cache_v1';
  static const String _keyAutoUnlockSettings = 'auto_unlock_settings_v1';
  static const String _keyUpdateLastCheckedAt = 'app_update_last_checked_at_v1';
  static const String _keyUpdateIgnoredTag = 'app_update_ignored_tag_v1';
  static const String _prefixQrCode = 'sp_qrcode_';
  static const String _prefixFavorites = 'favorite_devices_';
  static const String _prefixQuickDeviceOrder = 'quick_device_order_';

  static const Duration accessMetadataMaxAge = Duration(days: 7);

  final SharedPreferences _prefs;
  final _tokenData = _JsonPreference(TokenDataDto.fromJson);
  final _v1TokenData = _JsonPreference(V1TokenDto.fromJson);
  final _cloudSyncConfig = _JsonPreference((json) {
    final config = CloudSyncConfig.fromJson(json);
    return config.normalizedBaseUri != null &&
            CloudSyncConfig.validateSecret(config.secret) == null
        ? config
        : null;
  });
  final _sharedDeviceProfile = _JsonPreference((json) {
    final profile = SharedDeviceProfile.fromJson(json);
    return profile.isValid ? profile : null;
  });

  LocalStorageService(this._prefs);

  static Future<LocalStorageService> create() async {
    final prefs = await SharedPreferences.getInstance();
    return LocalStorageService(prefs);
  }

  /// §1.2 & §3.1 Returns or generates the 32-hex device fingerprint (`user_uuid`).
  String getOrCreateDeviceUuid() {
    final existing = _prefs.getString(_keyUserUuid);
    if (existing != null && existing.isNotEmpty) {
      return existing;
    }
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    final generated = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    _prefs.setString(_keyUserUuid, generated);
    return generated;
  }

  CloudSyncConfig? getCloudSyncConfig() =>
      _cloudSyncConfig.read(_prefs.get(_keyCloudSyncConfig));

  Future<void> saveCloudSyncConfig(CloudSyncConfig config) =>
      _writeCloudPreferences({_keyCloudSyncConfig: jsonEncode(config.toJson())});

  Future<void> clearCloudSyncConfig() =>
      _writeCloudPreferences({_keyCloudSyncConfig: null});

  SharedDeviceProfile? getSharedDeviceProfile() =>
      _sharedDeviceProfile.read(_prefs.get(_keySharedDeviceProfile));

  Future<void> saveSharedDeviceProfile(SharedDeviceProfile profile) =>
      _writeCloudPreferences({
        _keySharedDeviceProfile: jsonEncode(profile.toJson()),
      });

  Future<void> clearSharedDeviceProfile() =>
      _writeCloudPreferences({_keySharedDeviceProfile: null});

  bool get isCloudSyncEnabled => getCloudSyncConfig() != null;

  String getEffectiveDeviceUuid() =>
      getSharedDeviceProfile()?.deviceUuid ?? getOrCreateDeviceUuid();

  Future<void> clearCloudSyncState() async {
    await clearSession();
    await clearCloudSyncConfig();
    await clearSharedDeviceProfile();
  }

  Future<void> applyCloudSession(
    CloudSessionSnapshot snapshot,
    CloudSyncConfig config, {
    String? previousUserId,
  }) async {
    final v1Token = snapshot.v1Token;
    final switchedUser =
        (previousUserId ?? getTokenData()?.userId) != snapshot.token.userId;
    final projectCode = getProjectCode();
    await _writeCloudPreferences({
      _keySharedDeviceProfile: jsonEncode(snapshot.deviceProfile.toJson()),
      _keyUserToken: jsonEncode(snapshot.token.toJson()),
      _keyV1Token: v1Token == null ? null : jsonEncode(v1Token.toJson()),
      _keyCookies: jsonEncode(snapshot.cookies),
      _keyUserMobile: snapshot.mobile,
      _keyUserNickname: snapshot.nickname,
      _keyCloudSyncConfig: jsonEncode(config.toJson()),
      if (switchedUser) ...{
        _keyProjectCode: null,
        _keyStreetCode: null,
        _keyAccessMetadata: null,
        if (projectCode.isNotEmpty) '$_prefixQrCode$projectCode': null,
      },
    });
  }

  Future<void> _writeCloudPreferences(Map<String, String?> values) async {
    final previous = {for (final key in values.keys) key: _prefs.getString(key)};
    Future<void> write(Map<String, String?> entries) async {
      // SharedPreferences changes its in-memory values synchronously.
      final results = await Future.wait(
        entries.entries.map((entry) {
          final value = entry.value;
          return value == null
              ? _prefs.remove(entry.key)
              : _prefs.setString(entry.key, value);
        }),
      );
      if (results.contains(false)) throw StateError('云端会话写入失败');
    }

    try {
      await write(values);
    } catch (_) {
      await write(previous);
      rethrow;
    }
  }

  TokenDataDto? getTokenData() => _tokenData.read(_prefs.get(_keyUserToken));

  Future<void> saveTokenData(TokenDataDto token) async {
    await _prefs.setString(_keyUserToken, jsonEncode(token.toJson()));
  }

  V1TokenDto? getV1TokenData() => _v1TokenData.read(_prefs.get(_keyV1Token));

  Future<void> saveV1TokenData(V1TokenDto token) async {
    await _prefs.setString(_keyV1Token, jsonEncode(token.toJson()));
  }

  String getUserMobile() => _prefs.getString(_keyUserMobile) ?? '';

  Future<void> saveUserMobile(String mobile) async {
    await _prefs.setString(_keyUserMobile, mobile);
  }

  String getUserNickname() => _prefs.getString(_keyUserNickname) ?? '';

  Future<void> saveUserNickname(String nickname) async {
    await _prefs.setString(_keyUserNickname, nickname);
  }

  String getProjectCode() => _prefs.getString(_keyProjectCode) ?? '';

  Future<void> saveProjectCode(String code) async {
    await _prefs.setString(_keyProjectCode, code);
  }

  String getStreetCode() => _prefs.getString(_keyStreetCode) ?? '';

  Future<void> saveStreetCode(String code) async {
    await _prefs.setString(_keyStreetCode, code);
  }

  /// §5.8 QR code cache (`sp_qrcode_<projectCode>`).
  String? getCachedQrCode(String projectCode) {
    if (projectCode.isEmpty) return null;
    return _prefs.getString('$_prefixQrCode$projectCode');
  }

  Future<void> saveCachedQrCode(String projectCode, String qrPayload) async {
    if (projectCode.isEmpty) return;
    await _prefs.setString('$_prefixQrCode$projectCode', qrPayload);
  }

  /// Favorite door device keys per project.
  Set<String> getFavoriteDeviceKeys(String projectCode) {
    final key = '$_prefixFavorites${projectCode.isEmpty ? "default" : projectCode}';
    final list = _prefs.getStringList(key) ?? const <String>[];
    return list.toSet();
  }

  Future<void> saveFavoriteDeviceKeys(String projectCode, Set<String> keys) async {
    final key = '$_prefixFavorites${projectCode.isEmpty ? "default" : projectCode}';
    await _prefs.setStringList(key, keys.toList());
  }

  Map<String, List<String>> getAllFavoriteDeviceKeys() => {
    for (final key in _prefs.getKeys().where(
      (key) => key.startsWith(_prefixFavorites),
    ))
      key.substring(_prefixFavorites.length): List.unmodifiable(
        _prefs.getStringList(key) ?? const <String>[],
      ),
  };

  List<String> getQuickDeviceOrder(String projectCode) {
    final key =
        '$_prefixQuickDeviceOrder${projectCode.isEmpty ? "default" : projectCode}';
    return List.unmodifiable(_prefs.getStringList(key) ?? const <String>[]);
  }

  Future<void> saveQuickDeviceOrder(
    String projectCode,
    List<String> orderedKeys,
  ) async {
    final key =
        '$_prefixQuickDeviceOrder${projectCode.isEmpty ? "default" : projectCode}';
    await _prefs.setStringList(key, orderedKeys);
  }

  Map<String, List<String>> getAllQuickDeviceOrders() => {
    for (final key in _prefs.getKeys().where(
      (key) => key.startsWith(_prefixQuickDeviceOrder),
    ))
      key.substring(_prefixQuickDeviceOrder.length): List.unmodifiable(
        _prefs.getStringList(key) ?? const <String>[],
      ),
  };

  CloudPreferencesSnapshot readLocalCloudPreferences({int version = 0}) {
    final settings = getAutoUnlockSettings();
    return CloudPreferencesSnapshot(
      version: version,
      updatedAt: 0,
      favoriteDevicesByProject: getAllFavoriteDeviceKeys(),
      quickDeviceOrderByProject: getAllQuickDeviceOrders(),
      doorLocations: settings.doorLocations,
      disabledDoorLocationKeys: settings.disabledDoorLocationKeys.toList(),
    );
  }

  Future<void> applyCloudPreferences(CloudPreferencesSnapshot snapshot) async {
    final removals = <String>[];
    final favoriteWrites = <String, List<String>>{};
    final existingFavoriteKeys = _prefs.getKeys().where(
      (key) => key.startsWith(_prefixFavorites),
    );
    for (final key in existingFavoriteKeys) {
      final projectKey = key.substring(_prefixFavorites.length);
      if (snapshot.favoriteDevicesByProject[projectKey]?.isNotEmpty != true) {
        removals.add(key);
      }
    }
    for (final entry in snapshot.favoriteDevicesByProject.entries) {
      if (entry.value.isNotEmpty) {
        favoriteWrites['$_prefixFavorites${entry.key}'] = entry.value;
      }
    }

    final orderWrites = <String, List<String>>{};
    final existingOrderKeys = _prefs.getKeys().where(
      (key) => key.startsWith(_prefixQuickDeviceOrder),
    );
    for (final key in existingOrderKeys) {
      final projectKey = key.substring(_prefixQuickDeviceOrder.length);
      if (snapshot.quickDeviceOrderByProject[projectKey]?.isNotEmpty != true) {
        removals.add(key);
      }
    }
    for (final entry in snapshot.quickDeviceOrderByProject.entries) {
      if (entry.value.isNotEmpty) {
        orderWrites['$_prefixQuickDeviceOrder${entry.key}'] = entry.value;
      }
    }

    final current = getAutoUnlockSettings();
    final results = await Future.wait([
      ...removals.map(_prefs.remove),
      ...favoriteWrites.entries.map(
        (entry) => _prefs.setStringList(entry.key, entry.value),
      ),
      ...orderWrites.entries.map(
        (entry) => _prefs.setStringList(entry.key, entry.value),
      ),
    ]);
    if (results.contains(false)) throw StateError('云端偏好写入失败');
    await saveAutoUnlockSettings(
      current.copyWith(
        doorLocations: snapshot.doorLocations,
        disabledDoorLocationKeys: snapshot.disabledDoorLocationKeys.toSet(),
      ),
    );
  }

  /// Returns auto-unlock preferences only when they belong to the signed-in user.
  AutoUnlockSettings getAutoUnlockSettings() {
    final currentUserId = getTokenData()?.userId ?? '';
    final raw = _prefs.getString(_keyAutoUnlockSettings);
    if (currentUserId.isEmpty || raw == null || raw.isEmpty) {
      return const AutoUnlockSettings();
    }

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map || decoded['userId']?.toString() != currentUserId) {
        return const AutoUnlockSettings();
      }
      final settings = decoded['settings'];
      if (settings is! Map) return const AutoUnlockSettings();
      return AutoUnlockSettings.fromJson(
        settings.map((key, value) => MapEntry(key.toString(), value)),
      );
    } catch (_) {
      return const AutoUnlockSettings();
    }
  }

  Future<void> saveAutoUnlockSettings(AutoUnlockSettings settings) async {
    final userId = getTokenData()?.userId ?? '';
    if (userId.isEmpty) return;
    await _prefs.setString(
      _keyAutoUnlockSettings,
      jsonEncode({'userId': userId, 'settings': settings.toJson()}),
    );
  }

  /// Returns a recent access-control snapshot for the currently signed-in user.
  AccessMetadataCache? getCachedAccessMetadata({
    Duration maxAge = accessMetadataMaxAge,
    DateTime? now,
  }) {
    final currentUserId = getTokenData()?.userId ?? '';
    final raw = _prefs.getString(_keyAccessMetadata);
    if (currentUserId.isEmpty || raw == null || raw.isEmpty) return null;

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final cache = AccessMetadataCache.fromJson(
        decoded.map((key, value) => MapEntry(key.toString(), value)),
      );
      if (cache.userId != currentUserId) return null;

      final age = (now ?? DateTime.now()).toUtc().difference(cache.cachedAt);
      if (age > maxAge) return null;
      return cache;
    } catch (_) {
      return null;
    }
  }

  /// Saves access metadata after a dashboard refresh.
  Future<void> saveAccessMetadata({
    required HouseInfo currentHouse,
    HouseInfo? mainHouse,
    required List<HouseInfo> houses,
    required List<AccessDevice> devices,
    required PodConfigDto podConfig,
    required String userMobile,
    required String userDisplayName,
    DateTime? cachedAt,
  }) async {
    final userId = getTokenData()?.userId ?? '';
    if (userId.isEmpty) return;

    final cache = AccessMetadataCache(
      userId: userId,
      cachedAt: (cachedAt ?? DateTime.now()).toUtc(),
      currentHouse: currentHouse,
      mainHouse: mainHouse,
      houses: houses,
      devices: devices,
      podConfig: podConfig,
      userMobile: userMobile,
      userDisplayName: userDisplayName,
    );
    await _prefs.setString(_keyAccessMetadata, jsonEncode(cache.toJson()));
  }

  /// §1.3 Cookie persistence per host.
  Map<String, Map<String, String>> loadCookies() {
    final raw = _prefs.getString(_keyCookies);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final result = <String, Map<String, String>>{};
      for (final entry in decoded.entries) {
        if (entry.value is Map) {
          final inner = (entry.value as Map).map(
            (k, v) => MapEntry(k.toString(), v.toString()),
          );
          result[entry.key] = inner;
        }
      }
      return result;
    } catch (_) {
      return {};
    }
  }

  Future<void> saveCookies(Map<String, Map<String, String>> cookies) async {
    await _prefs.setString(_keyCookies, jsonEncode(cookies));
  }

  DateTime? getUpdateLastCheckedAt() {
    final millis = _prefs.getInt(_keyUpdateLastCheckedAt);
    if (millis == null || millis <= 0) return null;
    return DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true);
  }

  Future<void> saveUpdateLastCheckedAt(DateTime checkedAt) async {
    await _prefs.setInt(
      _keyUpdateLastCheckedAt,
      checkedAt.toUtc().millisecondsSinceEpoch,
    );
  }

  String? getIgnoredUpdateTag() {
    final tag = _prefs.getString(_keyUpdateIgnoredTag)?.trim();
    if (tag == null || tag.isEmpty) return null;
    return tag;
  }

  Future<void> saveIgnoredUpdateTag(String tagName) async {
    final trimmed = tagName.trim();
    if (trimmed.isEmpty) return;
    await _prefs.setString(_keyUpdateIgnoredTag, trimmed);
  }

  /// §2.6 Clear session data while preserving device UUID, favorites, update
  /// preferences, and account-scoped auto-unlock settings for a later login.
  Future<void> clearSession() async {
    final projectCode = getProjectCode();
    await Future.wait([
      _prefs.remove(_keyUserToken),
      _prefs.remove(_keyV1Token),
      _prefs.remove(_keyProjectCode),
      _prefs.remove(_keyStreetCode),
      _prefs.remove(_keyCookies),
      _prefs.remove(_keyAccessMetadata),
      if (projectCode.isNotEmpty) _prefs.remove('$_prefixQrCode$projectCode'),
    ]);
  }
}

/// Memoizes the decoded value against SharedPreferences' in-memory value.
/// Writes, removals, and transaction rollbacks all change that value directly.
class _JsonPreference<T> {
  final T? Function(Map<String, dynamic>) _decode;
  String? _raw;
  T? _value;

  _JsonPreference(this._decode);

  T? read(Object? value) {
    final raw = value is String && value.isNotEmpty ? value : null;
    if (_raw == raw) return _value;

    _raw = raw;
    _value = null;
    if (raw != null) {
      try {
        _value = _decode(jsonDecode(raw) as Map<String, dynamic>);
      } catch (_) {
        // Ignore malformed preferences.
      }
    }
    return _value;
  }
}
