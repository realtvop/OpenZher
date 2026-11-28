import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../domain/models/app_update.dart';
import '../../../../domain/models/auto_unlock_settings.dart';
import '../../../../domain/models/cloud_sync.dart';
import '../../../../domain/models/user_session.dart';

class SettingsScreen extends StatefulWidget {
  static final Uri githubRepoUri = Uri.parse(
    'https://github.com/realtvop/OpenZher',
  );

  final UserSession session;
  final Future<void> Function() onLogout;
  final VoidCallback onLoggedOut;
  final AutoUnlockSettings autoUnlockSettings;
  final AppVersion currentAppVersion;
  final AppReleaseInfo? availableUpdate;
  final Future<UpdateCheckResult> Function()? onCheckForUpdate;
  final Future<String?> Function(bool enabled)? onAutoUnlockEnabledChanged;
  final Future<void> Function(double radiusMeters)? onAutoUnlockRadiusChanged;
  final Future<void> Function(AutoUnlockPriority priority)?
  onAutoUnlockPriorityChanged;
  final Future<bool> Function(Uri uri)? onOpenUrl;
  final bool isCloudSyncMode;
  final CloudSyncConfig? cloudSyncConfig;
  final CloudSyncConfig? Function()? readCloudSyncConfig;
  final Future<CloudManualSyncResult> Function()? onSyncCloudNow;
  final Future<String> Function()? onSyncToWatch;
  final Future<void> Function(CloudLogoutScope scope)? onCloudLogout;

  const SettingsScreen({
    super.key,
    required this.session,
    required this.onLogout,
    required this.onLoggedOut,
    this.autoUnlockSettings = const AutoUnlockSettings(),
    this.currentAppVersion = AppVersion.unknown,
    this.availableUpdate,
    this.onCheckForUpdate,
    this.onAutoUnlockEnabledChanged,
    this.onAutoUnlockRadiusChanged,
    this.onAutoUnlockPriorityChanged,
    this.onOpenUrl,
    this.isCloudSyncMode = false,
    this.cloudSyncConfig,
    this.readCloudSyncConfig,
    this.onSyncCloudNow,
    this.onSyncToWatch,
    this.onCloudLogout,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _isLoggingOut = false;
  bool _isSavingAutoUnlock = false;
  bool _isOpeningExternalUrl = false;
  bool _isCheckingUpdate = false;
  bool _isSyncingCloud = false;
  bool _isSyncingToWatch = false;
  AppReleaseInfo? _availableUpdate;
  CloudSyncConfig? _cloudSyncConfig;
  late AutoUnlockSettings _autoUnlockSettings;

  @override
  void initState() {
    super.initState();
    _autoUnlockSettings = widget.autoUnlockSettings;
    _availableUpdate = widget.availableUpdate;
    _cloudSyncConfig = widget.cloudSyncConfig;
  }

  Future<void> _openExternalUri(
    Uri uri, {
    required String failureMessage,
  }) async {
    if (_isOpeningExternalUrl) return;
    setState(() => _isOpeningExternalUrl = true);
    var launched = false;
    try {
      final opener = widget.onOpenUrl;
      launched = opener != null
          ? await opener(uri)
          : await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      launched = false;
    } finally {
      if (mounted) {
        setState(() => _isOpeningExternalUrl = false);
      }
    }
    if (!mounted || launched) return;

    await Clipboard.setData(ClipboardData(text: uri.toString()));
    if (!mounted) return;
    M3ESnackbar.show(
      context,
      message: failureMessage,
      duration: const Duration(seconds: 3),
    );
  }

  Future<void> _openGithubRepo() {
    return _openExternalUri(
      SettingsScreen.githubRepoUri,
      failureMessage: '无法打开浏览器，已复制 GitHub 链接',
    );
  }

  Future<void> _checkForUpdate() async {
    if (_isCheckingUpdate) return;
    final checker = widget.onCheckForUpdate;
    if (checker == null) {
      M3ESnackbar.show(
        context,
        message: '当前环境不支持检查更新',
        duration: const Duration(seconds: 2),
      );
      return;
    }

    setState(() => _isCheckingUpdate = true);
    late final UpdateCheckResult result;
    try {
      result = await checker();
    } finally {
      if (mounted) {
        setState(() => _isCheckingUpdate = false);
      }
    }
    if (!mounted) return;

    switch (result.status) {
      case UpdateCheckStatus.updateAvailable:
        final release = result.release;
        if (release == null) return;
        setState(() => _availableUpdate = release);
        final shouldOpen = await M3EDialog.show<bool>(
          context,
          dialog: M3EDialog(
            title: '发现新版本',
            content: Text(
              '当前版本 ${widget.currentAppVersion.displayLabel}，最新版本 ${release.displayVersion}',
            ),
            actions: [
              M3EButton.text(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('取消'),
              ),
              M3EButton.tonal(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('前往下载'),
              ),
            ],
          ),
        );
        if (shouldOpen == true && mounted) {
          await _openExternalUri(
            release.releaseUri,
            failureMessage: '无法打开浏览器，已复制发布页链接',
          );
        }
        break;
      case UpdateCheckStatus.upToDate:
        setState(() => _availableUpdate = null);
        M3ESnackbar.show(
          context,
          message: '当前已是最新版本',
          duration: const Duration(seconds: 2),
        );
        break;
      case UpdateCheckStatus.failed:
        M3ESnackbar.show(
          context,
          message: result.errorMessage ?? '检查更新失败',
          duration: const Duration(seconds: 2),
        );
        break;
    }
  }

  Future<void> _setAutoUnlockEnabled(bool enabled) async {
    if (_isSavingAutoUnlock) return;
    setState(() => _isSavingAutoUnlock = true);
    final error = await widget.onAutoUnlockEnabledChanged?.call(enabled);
    if (!mounted) return;
    setState(() {
      _isSavingAutoUnlock = false;
      if (error == null) {
        _autoUnlockSettings = _autoUnlockSettings.copyWith(enabled: enabled);
      }
    });
    if (error != null) {
      M3ESnackbar.show(
        context,
        message: error,
        duration: const Duration(seconds: 3),
      );
    }
  }

  void _setRadiusPreview(double radiusMeters) {
    setState(() {
      _autoUnlockSettings = _autoUnlockSettings.copyWith(
        radiusMeters: radiusMeters.roundToDouble(),
      );
    });
  }

  Future<void> _saveRadius(double radiusMeters) async {
    await widget.onAutoUnlockRadiusChanged?.call(radiusMeters.roundToDouble());
  }

  Future<void> _setPriority(Set<AutoUnlockPriority> selected) async {
    if (selected.isEmpty) return;
    final priority = selected.first;
    setState(() {
      _autoUnlockSettings = _autoUnlockSettings.copyWith(priority: priority);
    });
    await widget.onAutoUnlockPriorityChanged?.call(priority);
  }

  String get _nickname {
    final nickname = widget.session.nickname?.trim();
    return nickname == null || nickname.isEmpty ? '未设置' : nickname;
  }

  String get _mobile {
    final mobile = widget.session.mobile?.trim();
    return mobile == null || mobile.isEmpty ? '未记录' : mobile;
  }

  String _formatTimestamp(DateTime timestamp) {
    final local = timestamp.toLocal();
    final year = local.year.toString().padLeft(4, '0');
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return '$year-$month-$day $hour:$minute';
  }

  String _cloudRefreshSummary(CloudSyncConfig config) {
    final statusText = switch (config.lastRefreshStatus) {
      CloudRefreshStatus.ok => '正常',
      CloudRefreshStatus.failed =>
        '上次保活失败${config.lastRefreshErrorCode != null ? ' (${config.lastRefreshErrorCode})' : ''}',
      CloudRefreshStatus.never => '待同步',
    };
    final timestamp = config.lastRefreshedAt ?? config.lastSyncedAt;
    if (timestamp == null) return statusText;
    return '$statusText · ${_formatTimestamp(timestamp)}';
  }

  Future<void> _copyWorkerUrl(CloudSyncConfig config) async {
    await Clipboard.setData(ClipboardData(text: config.workerUrl));
    if (!mounted) return;
    M3ESnackbar.show(
      context,
      message: '已复制 Worker 地址',
      duration: const Duration(seconds: 2),
    );
  }

  Future<void> _syncCloudNow() async {
    if (_isSyncingCloud) return;
    final syncAction = widget.onSyncCloudNow;
    if (syncAction == null) return;

    setState(() => _isSyncingCloud = true);
    CloudManualSyncResult? result;
    try {
      result = await syncAction();
    } catch (error) {
      if (mounted) {
        M3ESnackbar.show(
          context,
          message: '同步失败：$error',
          duration: const Duration(seconds: 2),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSyncingCloud = false);
      }
    }
    if (!mounted || result == null) return;

    if (result.status == CloudManualSyncStatus.sessionCleared) {
      Navigator.of(context).pop();
      widget.onLoggedOut();
      return;
    }

    setState(() {
      _cloudSyncConfig = widget.readCloudSyncConfig?.call() ?? _cloudSyncConfig;
    });
    M3ESnackbar.show(
      context,
      message: result.message,
      duration: const Duration(seconds: 2),
    );
  }

  Future<void> _syncToWatch() async {
    if (_isSyncingToWatch) return;
    final syncAction = widget.onSyncToWatch;
    if (syncAction == null) return;

    setState(() => _isSyncingToWatch = true);
    String? message;
    try {
      message = await syncAction();
    } catch (error) {
      message = '同步到 Apple Watch 失败：$error';
    } finally {
      if (mounted) {
        setState(() => _isSyncingToWatch = false);
      }
    }
    if (!mounted || message == null || message.isEmpty) return;
    M3ESnackbar.show(
      context,
      message: message,
      duration: const Duration(seconds: 3),
    );
  }

  Future<void> _confirmCopyPairingJson(CloudSyncConfig config) async {
    final confirmed = await M3EDialog.show<bool>(
      context,
      dialog: M3EDialog(
        title: '复制配对配置',
        content: const Text(
          '配对配置包含 Worker 地址与访问密钥，请仅粘贴到自己的设备并注意保护剪贴板安全',
        ),
        actions: [
          M3EButton.text(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          M3EButton.tonal(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('复制'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    await Clipboard.setData(ClipboardData(text: config.toPairingJson()));
    if (!mounted) return;
    M3ESnackbar.show(
      context,
      message: '已复制配对配置',
      duration: const Duration(seconds: 2),
    );
  }

  Future<void> _confirmLogout() async {
    if (widget.isCloudSyncMode) {
      final scheme = M3ETheme.of(context).colorScheme;
      final scope = await M3EDialog.show<CloudLogoutScope>(
        context,
        dialog: M3EDialog(
          title: '退出登录',
          content: const Text(
            '仅退出本机不会影响其他已配对设备；清空云端凭据将使所有设备退出登录',
          ),
          actions: [
            M3EButton.text(
              onPressed: () => Navigator.of(context).pop(null),
              child: const Text('取消'),
            ),
            M3EButton.tonal(
              onPressed: () =>
                  Navigator.of(context).pop(CloudLogoutScope.localOnly),
              child: const Text('仅退出本机'),
            ),
            M3EButton.text(
              onPressed: () => Navigator.of(
                context,
              ).pop(CloudLogoutScope.clearCloudAndLogout),
              child: Text(
                '清空云端并退出',
                style: TextStyle(color: scheme.error),
              ),
            ),
          ],
        ),
      );
      if (scope == null || !mounted) return;

      setState(() => _isLoggingOut = true);
      try {
        if (widget.onCloudLogout != null) {
          await widget.onCloudLogout!(scope);
        } else {
          await widget.onLogout();
        }
        if (!mounted) return;
        Navigator.of(context).pop();
        widget.onLoggedOut();
      } catch (error) {
        if (!mounted) return;
        setState(() => _isLoggingOut = false);
        M3ESnackbar.show(
          context,
          message: '退出登录失败：$error',
          duration: const Duration(seconds: 2),
        );
      }
      return;
    }

    final confirmed = await M3EDialog.show<bool>(
      context,
      dialog: M3EDialog(
        title: '退出登录',
        actions: [
          M3EButton.text(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          M3EButton.tonal(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('退出'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _isLoggingOut = true);
    try {
      await widget.onLogout();
      if (!mounted) return;
      Navigator.of(context).pop();
      widget.onLoggedOut();
    } catch (error) {
      if (!mounted) return;
      setState(() => _isLoggingOut = false);
      M3ESnackbar.show(
        context,
        message: '退出登录失败：$error',
        duration: const Duration(seconds: 2),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = M3ETheme.of(context);
    final scheme = theme.colorScheme;
    final emphasized = theme.typography.emphasized;

    return Scaffold(
      backgroundColor: scheme.surface,
      appBar: M3EAppBar.top(
        backgroundColor: scheme.surface,
        leading: M3EIconButton(
          variant: M3EIconButtonVariant.standard,
          tooltip: '返回',
          semanticLabel: '返回',
          onPressed: () => Navigator.of(context).maybePop(),
          icon: const Icon(M3EIcons.arrow_back_rounded),
        ),
        title: Text(
          '设置',
          style: emphasized.titleLarge.copyWith(color: scheme.onSurface),
        ),
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
          children: [
            Text(
              '账号信息',
              style: emphasized.titleMedium.copyWith(color: scheme.onSurface),
            ),
            const SizedBox(height: 12),
            M3EList(
              color: scheme.surfaceContainerLow,
              outerRadius: 20,
              innerRadius: 4,
              gap: 2,
              itemCount: 3,
              itemBuilder: (context, index) {
                return switch (index) {
                  0 => M3EListItem(
                    headline: '昵称',
                    supportingText: _nickname,
                    leading: _SettingsItemIcon(
                      icon: M3EIcons.person_rounded,
                      color: scheme.primaryContainer,
                      foregroundColor: scheme.onPrimaryContainer,
                    ),
                  ),
                  1 => M3EListItem(
                    headline: '手机号',
                    supportingText: _mobile,
                    leading: _SettingsItemIcon(
                      icon: M3EIcons.phone_iphone_rounded,
                      color: scheme.secondaryContainer,
                      foregroundColor: scheme.onSecondaryContainer,
                    ),
                  ),
                  _ => M3EListItem(
                    headline: '用户 ID',
                    supportingText: widget.session.userId,
                    leading: _SettingsItemIcon(
                      icon: M3EIcons.badge_rounded,
                      color: scheme.tertiaryContainer,
                      foregroundColor: scheme.onTertiaryContainer,
                    ),
                  ),
                };
              },
            ),
            if (widget.isCloudSyncMode && _cloudSyncConfig != null) ...[
              const SizedBox(height: 24),
              Text(
                '云同步',
                style: emphasized.titleMedium.copyWith(color: scheme.onSurface),
              ),
              const SizedBox(height: 12),
              M3EList(
                color: scheme.surfaceContainerLow,
                outerRadius: 20,
                innerRadius: 4,
                gap: 2,
                itemCount: !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS
                    ? 5
                    : 4,
                onTap: (index) {
                  final config = _cloudSyncConfig;
                  if (config == null) return;
                  switch (index) {
                    case 0:
                      _copyWorkerUrl(config);
                      break;
                    case 2:
                      if (!_isSyncingCloud) _syncCloudNow();
                      break;
                    case 3:
                      _confirmCopyPairingJson(config);
                      break;
                    case 4:
                      if (!_isSyncingToWatch) _syncToWatch();
                      break;
                  }
                },
                itemBuilder: (context, index) {
                  final config = _cloudSyncConfig!;
                  return switch (index) {
                    0 => M3EListItem(
                      headline: 'Worker 地址',
                      supportingText: config.workerHost,
                      leading: _SettingsItemIcon(
                        icon: M3EIcons.dns_rounded,
                        color: scheme.primaryContainer,
                        foregroundColor: scheme.onPrimaryContainer,
                      ),
                      trailing: Icon(
                        M3EIcons.content_copy_rounded,
                        size: 20,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    1 => M3EListItem(
                      headline: '自动保活状态',
                      supportingText: _cloudRefreshSummary(config),
                      leading: _SettingsItemIcon(
                        icon: config.lastRefreshStatus ==
                                CloudRefreshStatus.failed
                            ? M3EIcons.cloud_off_rounded
                            : M3EIcons.cloud_done_rounded,
                        color: config.lastRefreshStatus ==
                                CloudRefreshStatus.failed
                            ? scheme.errorContainer
                            : scheme.secondaryContainer,
                        foregroundColor: config.lastRefreshStatus ==
                                CloudRefreshStatus.failed
                            ? scheme.onErrorContainer
                            : scheme.onSecondaryContainer,
                      ),
                    ),
                    2 => M3EListItem(
                      headline: '立即同步',
                      supportingText: '从 Worker 拉取最新凭据状态',
                      leading: _SettingsItemIcon(
                        icon: M3EIcons.sync_rounded,
                        color: scheme.tertiaryContainer,
                        foregroundColor: scheme.onTertiaryContainer,
                      ),
                      trailing: _isSyncingCloud
                          ? const SizedBox(
                              width: 24,
                              height: 24,
                              child: Center(
                                child: M3ELoadingIndicator(size: 20),
                              ),
                            )
                          : Icon(
                              M3EIcons.cloud_sync_rounded,
                              size: 20,
                              color: scheme.onSurfaceVariant,
                            ),
                    ),
                    3 => M3EListItem(
                      headline: '复制配对配置',
                      supportingText: '用于在其他设备导入此云同步配置',
                      leading: _SettingsItemIcon(
                        icon: M3EIcons.key_rounded,
                        color: scheme.secondaryContainer,
                        foregroundColor: scheme.onSecondaryContainer,
                      ),
                      trailing: Icon(
                        M3EIcons.content_copy_rounded,
                        size: 20,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    _ => M3EListItem(
                      headline: '同步到 Apple Watch',
                      supportingText: '将云同步配置推送到已配对的手表',
                      leading: _SettingsItemIcon(
                        icon: Icons.watch_rounded,
                        color: scheme.primaryContainer,
                        foregroundColor: scheme.onPrimaryContainer,
                      ),
                      trailing: _isSyncingToWatch
                          ? const SizedBox(
                              width: 24,
                              height: 24,
                              child: Center(
                                child: M3ELoadingIndicator(size: 20),
                              ),
                            )
                          : Icon(
                              M3EIcons.sync_rounded,
                              size: 20,
                              color: scheme.onSurfaceVariant,
                            ),
                    ),
                  };
                },
              ),
            ],
            const SizedBox(height: 24),
            Text(
              '自动解锁',
              style: emphasized.titleMedium.copyWith(color: scheme.onSurface),
            ),
            const SizedBox(height: 12),
            M3EList(
              color: scheme.surfaceContainerLow,
              outerRadius: 20,
              innerRadius: 4,
              gap: 2,
              itemCount: 1,
              onTap: _isSavingAutoUnlock
                  ? null
                  : (_) => _setAutoUnlockEnabled(!_autoUnlockSettings.enabled),
              itemBuilder: (context, _) => M3EListItem(
                headline: '启动时自动开门',
                supportingText: _autoUnlockSettings.enabled
                    ? _autoUnlockSettings.doorLocations.isEmpty
                          ? '首次手动开门成功后记录该门位置'
                          : '已记录 ${_autoUnlockSettings.doorLocations.length} 个门禁位置'
                    : '仅在手动开启后定位并尝试开门',
                leading: _SettingsItemIcon(
                  icon: M3EIcons.location_on_rounded,
                  color: scheme.primaryContainer,
                  foregroundColor: scheme.onPrimaryContainer,
                ),
                trailing: _isSavingAutoUnlock
                    ? const SizedBox(
                        width: 48,
                        height: 48,
                        child: Center(child: M3ELoadingIndicator(size: 28)),
                      )
                    : M3ESwitch(
                        value: _autoUnlockSettings.enabled,
                        semanticLabel: '启动时自动开门',
                        onChanged: _setAutoUnlockEnabled,
                      ),
              ),
            ),
            if (_autoUnlockSettings.enabled) ...[
              const SizedBox(height: 12),
              _AutoUnlockControls(
                settings: _autoUnlockSettings,
                onRadiusChanged: _setRadiusPreview,
                onRadiusChangeEnd: _saveRadius,
                onPriorityChanged: _setPriority,
              ),
            ],
            const SizedBox(height: 24),
            Text(
              '关于',
              style: emphasized.titleMedium.copyWith(color: scheme.onSurface),
            ),
            const SizedBox(height: 12),
            M3EList(
              color: scheme.surfaceContainerLow,
              outerRadius: 20,
              innerRadius: 4,
              gap: 2,
              itemCount: 2,
              onTap: (index) {
                if (index == 0) {
                  if (!_isCheckingUpdate) _checkForUpdate();
                } else {
                  if (!_isOpeningExternalUrl) _openGithubRepo();
                }
              },
              itemBuilder: (context, index) {
                return switch (index) {
                  0 => M3EListItem(
                    headline: '检查更新',
                    supportingText: _availableUpdate != null
                        ? '当前 ${widget.currentAppVersion.displayLabel} · 发现新版本 ${_availableUpdate!.displayVersion}'
                        : '当前版本 ${widget.currentAppVersion.displayLabel}',
                    leading: _SettingsItemIcon(
                      icon: Icons.system_update_rounded,
                      color: scheme.primaryContainer,
                      foregroundColor: scheme.onPrimaryContainer,
                    ),
                    trailing: _isCheckingUpdate
                        ? const SizedBox(
                            width: 24,
                            height: 24,
                            child: Center(
                              child: M3ELoadingIndicator(size: 20),
                            ),
                          )
                        : Icon(
                            M3EIcons.open_in_new_rounded,
                            size: 20,
                            color: scheme.onSurfaceVariant,
                          ),
                  ),
                  _ => M3EListItem(
                    headline: '在 GitHub 上点个 Star',
                    supportingText: '觉得开这儿好用？欢迎前往 realtvop/OpenZher 点颗 Star 支持一下',
                    leading: _SettingsItemIcon(
                      icon: M3EIcons.star_rounded,
                      color: scheme.tertiaryContainer,
                      foregroundColor: scheme.onTertiaryContainer,
                    ),
                    trailing: Icon(
                      M3EIcons.open_in_new_rounded,
                      size: 20,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                };
              },
            ),
            const SizedBox(height: 24),
            M3EButton.tonal(
              size: M3EButtonSize.md,
              shape: M3EButtonShape.round,
              enabled: !_isLoggingOut,
              onPressed: _isLoggingOut ? null : _confirmLogout,
              child: _isLoggingOut
                  ? const M3ELoadingIndicator(size: 28)
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(M3EIcons.logout_rounded, color: scheme.error),
                        const SizedBox(width: 8),
                        Text('退出登录', style: TextStyle(color: scheme.error)),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AutoUnlockControls extends StatelessWidget {
  final AutoUnlockSettings settings;
  final ValueChanged<double> onRadiusChanged;
  final ValueChanged<double> onRadiusChangeEnd;
  final ValueChanged<Set<AutoUnlockPriority>> onPriorityChanged;

  const _AutoUnlockControls({
    required this.settings,
    required this.onRadiusChanged,
    required this.onRadiusChangeEnd,
    required this.onPriorityChanged,
  });

  @override
  Widget build(BuildContext context) {
    final theme = M3ETheme.of(context);
    final scheme = theme.colorScheme;
    final emphasized = theme.typography.emphasized;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '触发半径',
                    style: emphasized.titleSmall.copyWith(
                      color: scheme.onSurface,
                    ),
                  ),
                ),
                Text(
                  '${settings.radiusMeters.round()} 米',
                  style: TextStyle(color: scheme.primary),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '启动时位于已记录门禁的 5–20 米内才会触发',
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 8),
            M3ESlider(
              value: settings.radiusMeters,
              min: AutoUnlockSettings.minimumRadiusMeters,
              max: AutoUnlockSettings.maximumRadiusMeters,
              divisions: 15,
              label: '${settings.radiusMeters.round()} 米',
              semanticLabel: '自动解锁触发半径',
              haptic: M3EHapticFeedback.light,
              onChanged: onRadiusChanged,
              onChangeEnd: onRadiusChangeEnd,
            ),
            const SizedBox(height: 16),
            Text(
              '开门方式优先级',
              style: emphasized.titleSmall.copyWith(color: scheme.onSurface),
            ),
            const SizedBox(height: 8),
            M3ESegmentedButton<AutoUnlockPriority>(
              semanticLabel: '自动解锁开门方式优先级',
              segments: const [
                M3ESegment(
                  value: AutoUnlockPriority.remoteFirst,
                  label: '网络优先',
                  icon: Icon(M3EIcons.wifi_rounded),
                ),
                M3ESegment(
                  value: AutoUnlockPriority.bluetoothFirst,
                  label: '蓝牙优先',
                  icon: Icon(M3EIcons.bluetooth_rounded),
                ),
              ],
              selected: {settings.priority},
              onSelectionChanged: onPriorityChanged,
            ),
            const SizedBox(height: 8),
            Text(
              '优先方式失败后，会自动尝试另一种可用方式。',
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

class _SettingsItemIcon extends StatelessWidget {
  final IconData icon;
  final Color color;
  final Color foregroundColor;

  const _SettingsItemIcon({
    required this.icon,
    required this.color,
    required this.foregroundColor,
  });

  @override
  Widget build(BuildContext context) {
    return M3EShapeContainer.cookie6Sided(
      width: 40,
      height: 40,
      color: color,
      child: Center(child: Icon(icon, size: 20, color: foregroundColor)),
    );
  }
}
