import 'package:flutter/services.dart';

class DeviceInfo {
  final String model;
  final String osVersion;

  const DeviceInfo({required this.model, required this.osVersion});
}

class DeviceInfoService {
  static const _channel = MethodChannel(
    'github.realtvop.openzher/device_info',
  );

  static const _unknown = DeviceInfo(model: 'Unknown', osVersion: 'Unknown');

  static Future<DeviceInfo> load() async {
    try {
      final data = await _channel.invokeMapMethod<String, String>(
        'getDeviceInfo',
      );
      return DeviceInfo(
        model: _normalize(data?['model']),
        osVersion: _normalize(data?['osVersion']),
      );
    } on PlatformException {
      return _unknown;
    } on MissingPluginException {
      return _unknown;
    }
  }

  static String _normalize(String? value) {
    final normalized = value?.replaceAll(RegExp(r'[\r\n]'), ' ').trim() ?? '';
    return normalized.isEmpty ? 'Unknown' : normalized;
  }
}
