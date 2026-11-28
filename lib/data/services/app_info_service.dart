import 'package:flutter/services.dart';

import '../../domain/models/app_update.dart';

/// Reads the installed app version and build number from native platform APIs.
class AppInfoService {
  static const _channel = MethodChannel('github.realtvop.openzher/app_info');

  static Future<AppVersion> load() async {
    try {
      final data = await _channel.invokeMapMethod<String, String>(
        'getAppVersion',
      );
      if (data == null) return AppVersion.unknown;
      final versionName = _normalize(data['versionName']);
      if (versionName.isEmpty) return AppVersion.unknown;
      return AppVersion(
        versionName: versionName,
        buildNumber: _normalize(data['buildNumber']),
      );
    } on PlatformException {
      return AppVersion.unknown;
    } on MissingPluginException {
      return AppVersion.unknown;
    }
  }

  static String _normalize(String? value) {
    return value?.replaceAll(RegExp(r'[\r\n]'), ' ').trim() ?? '';
  }
}
