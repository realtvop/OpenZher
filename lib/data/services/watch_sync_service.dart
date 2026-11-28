import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../domain/models/cloud_sync.dart';

class WatchStatus {
  final bool isSupported;
  final bool isPaired;
  final bool isWatchAppInstalled;
  final bool isReachable;

  const WatchStatus({
    required this.isSupported,
    required this.isPaired,
    required this.isWatchAppInstalled,
    required this.isReachable,
  });

  static const WatchStatus unsupported = WatchStatus(
    isSupported: false,
    isPaired: false,
    isWatchAppInstalled: false,
    isReachable: false,
  );
}

class WatchPushResult {
  final bool ok;
  final bool deliveredImmediately;
  final bool isPaired;
  final bool isWatchAppInstalled;
  final String message;

  const WatchPushResult({
    required this.ok,
    required this.deliveredImmediately,
    required this.message,
    this.isPaired = false,
    this.isWatchAppInstalled = false,
  });
}

class WatchSyncService {
  static const String channelName = 'github.realtvop.openzher/watch_sync';

  final MethodChannel _channel;

  WatchSyncService({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  bool get isSupportedPlatform =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  Future<WatchStatus> getWatchStatus() async {
    if (!isSupportedPlatform) return WatchStatus.unsupported;
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'getWatchStatus',
      );
      if (result == null) return WatchStatus.unsupported;
      return WatchStatus(
        isSupported: result['isSupported'] == true,
        isPaired: result['isPaired'] == true,
        isWatchAppInstalled: result['isWatchAppInstalled'] == true,
        isReachable: result['isReachable'] == true,
      );
    } on MissingPluginException {
      return WatchStatus.unsupported;
    } on PlatformException {
      return WatchStatus.unsupported;
    }
  }

  Future<WatchPushResult> pushPairingConfig(CloudSyncConfig config) async {
    if (!isSupportedPlatform) {
      return const WatchPushResult(
        ok: false,
        deliveredImmediately: false,
        message: '仅 iOS 设备支持同步到 Apple Watch',
      );
    }

    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'pushPairingConfig',
        <String, dynamic>{
          'workerUrl': config.workerUrl,
          'secret': config.secret,
          'pushedAt': DateTime.now().millisecondsSinceEpoch,
        },
      );
      if (result == null) {
        return const WatchPushResult(
          ok: false,
          deliveredImmediately: false,
          message: '同步到 Apple Watch 失败：未收到响应',
        );
      }
      final ok = result['ok'] == true;
      final deliveredImmediately = result['deliveredImmediately'] == true;
      final isPaired = result['isPaired'] == true;
      final isWatchAppInstalled = result['isWatchAppInstalled'] == true;
      final rawMessage = result['message'] as String?;
      final message = (rawMessage != null && rawMessage.trim().isNotEmpty)
          ? rawMessage.trim()
          : (ok ? '已同步到 Apple Watch' : '同步到 Apple Watch 失败');
      return WatchPushResult(
        ok: ok,
        deliveredImmediately: deliveredImmediately,
        isPaired: isPaired,
        isWatchAppInstalled: isWatchAppInstalled,
        message: message,
      );
    } on MissingPluginException {
      return const WatchPushResult(
        ok: false,
        deliveredImmediately: false,
        message: '当前环境不支持 Apple Watch 同步',
      );
    } on PlatformException catch (error) {
      return WatchPushResult(
        ok: false,
        deliveredImmediately: false,
        message: error.message?.trim().isNotEmpty == true
            ? error.message!.trim()
            : '同步到 Apple Watch 失败',
      );
    }
  }

  /// 静默尝试推送云同步配置到手表，捕获所有异常以免影响主 App 流程或单测。
  Future<void> syncIfAvailable(CloudSyncConfig? config) async {
    if (config == null || !isSupportedPlatform) return;
    try {
      await pushPairingConfig(config);
    } catch (_) {
      // 忽略静默同步过程中的任何异常（含 MissingPluginException / PlatformException）
    }
  }
}
