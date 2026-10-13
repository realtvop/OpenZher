import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_app/data/crypto/zhuzher_crypto.dart';
import 'package:flutter_app/data/services/api_client.dart';
import 'package:flutter_app/data/services/device_info_service.dart';
import 'package:flutter_app/data/services/local_storage_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('github.realtvop.openzher/device_info');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('native device info reaches both User-Agent and trust report', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'getDeviceInfo');
      return {'model': 'Test Model', 'osVersion': '12.3'};
    });
    final deviceInfo = await DeviceInfoService.load();
    SharedPreferences.setMockInitialValues({});
    final storage = await LocalStorageService.create();
    final requests = <http.Request>[];
    final client = MockClient((request) async {
      requests.add(request);
      return http.Response('{}', 200);
    });
    addTearDown(client.close);
    final api = ZhuzherApiClient(
      storage: storage,
      deviceInfo: deviceInfo,
      httpClient: client,
    );

    await api.reportDeviceTrust('TEST_USER_0001');

    expect(requests, hasLength(1));
    final request = requests.single;
    expect(
      request.headers['User-Agent'],
      'Zhuzher-Android-${ZhuzherCrypto.appVersionName}-Test Model-12.3',
    );
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    expect(body['model'], 'Test Model');
    expect(body['os_version'], '12.3');
    expect(
      request.headers['X-Sign'],
      ZhuzherCrypto.computeDeviceSign(
        deviceId: request.headers['X-Device-ID']!,
        timestampMs: request.headers['X-Timestamp']!,
      ),
    );
  });

  test('missing native channel uses explicit unknown values', () async {
    final info = await DeviceInfoService.load();
    expect(info.model, 'Unknown');
    expect(info.osVersion, 'Unknown');
  });

  test('native errors use explicit unknown values', () async {
    messenger.setMockMethodCallHandler(channel, (_) async {
      throw PlatformException(code: 'unavailable');
    });
    final info = await DeviceInfoService.load();
    expect(info.model, 'Unknown');
    expect(info.osVersion, 'Unknown');
  });

  test('blank fields fall back and line breaks cannot enter headers', () async {
    messenger.setMockMethodCallHandler(channel, (_) async {
      return {'model': ' Test\r\nModel ', 'osVersion': ' '};
    });
    final info = await DeviceInfoService.load();
    expect(info.model, 'Test  Model');
    expect(info.osVersion, 'Unknown');
  });
}
