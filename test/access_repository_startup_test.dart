import 'dart:async';
import 'dart:convert';

import 'package:flutter_app/data/models/api_models.dart';
import 'package:flutter_app/data/repositories/access_repository.dart';
import 'package:flutter_app/data/services/api_client.dart';
import 'package:flutter_app/data/services/ble_door_service.dart';
import 'package:flutter_app/data/services/device_info_service.dart';
import 'package:flutter_app/data/services/local_storage_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('dashboard provides QR context before door requests finish', () async {
    SharedPreferences.setMockInitialValues({});
    final storage = await LocalStorageService.create();
    await storage.saveTokenData(
      const TokenDataDto(
        accessToken: 'access-token',
        refreshToken: 'refresh-token',
        expires: 2000000000,
        expiresIn: 3600,
        userId: 'USER-1',
      ),
    );
    await storage.saveStreetCode('STREET-1');
    await storage.saveProjectCode('PROJECT-1');
    await storage.saveUserMobile('13800138000');

    final requestedPaths = <String>[];
    final housesResponse = Completer<http.Response>();
    final doorsResponse = Completer<http.Response>();
    final client = MockClient((request) {
      requestedPaths.add(request.url.path);
      if (request.url.path.endsWith('/zhuzher/user/detail')) {
        return Future.value(
          _response({
            'id': 'USER-1',
            'nickname': '测试用户',
            'mobile': '13800138000',
            'mainHouseCode': 'HOUSE-1',
            'mainHouseName': '1 栋 101',
            'mainBuidingCode': 'BUILDING-1',
            'mainBuildingName': '1 栋',
            'mainProjectCode': 'PROJECT-1',
            'mainProjectName': '测试社区',
            'mainStreetCode': 'STREET-1',
          }),
        );
      }
      if (request.url.path.contains('/project/houses/')) {
        return housesResponse.future;
      }
      if (request.url.path.endsWith('/flowersea/app/config')) {
        return Future.value(_response(<String, dynamic>{}));
      }
      if (request.url.path.endsWith('/open/v2/devices')) {
        return doorsResponse.future;
      }
      if (request.url.path.endsWith('/entrance/v1/devices')) {
        return Future.value(_response({'yunding': <dynamic>[]}));
      }
      if (request.url.path.endsWith('/reserve/getAuthList')) {
        return Future.value(_response(<dynamic>[]));
      }
      fail('Unexpected startup request: ${request.url}');
    });
    addTearDown(client.close);
    final apiClient = ZhuzherApiClient(
      storage: storage,
      deviceInfo: const DeviceInfo(model: 'Test', osVersion: '1'),
      httpClient: client,
    );
    final repository = AccessRepository(
      apiClient: apiClient,
      storage: storage,
      bleService: BleDoorService(),
    );

    String? qrHouseCode;
    final dashboardFuture = repository.loadDashboard(
      onQrContextReady: (house, _) => qrHouseCode = house.houseCode,
    );
    for (var i = 0; i < 20 && requestedPaths.length < 6; i += 1) {
      await Future<void>.delayed(Duration.zero);
    }

    expect(
      requestedPaths,
      isNot(contains('/hermes/api/street/main')),
      reason: 'A persisted street code must skip the old first network round.',
    );
    expect(requestedPaths, contains('/p/chaos/flowersea/app/config'));
    expect(requestedPaths, contains('/p/chaos/spass/api/open/v2/devices'));
    expect(requestedPaths, contains('/p/chaos/fd/api/entrance/v1/devices'));
    expect(
      requestedPaths,
      contains('/acs-app-api/appi/busi/reserve/getAuthList'),
    );

    housesResponse.complete(
      _response([
        {
          'userId': 'USER-1',
          'houseCode': 'HOUSE-1',
          'houseName': '1 栋 101',
          'projectCode': 'PROJECT-1',
          'projectName': '测试社区',
          'buildingCode': 'BUILDING-1',
          'buildingName': '1 栋',
        },
      ]),
    );
    await Future<void>.delayed(Duration.zero);
    expect(qrHouseCode, 'HOUSE-1');

    doorsResponse.complete(_response(<dynamic>[]));
    final snapshot = await dashboardFuture;

    expect(snapshot.currentHouse.houseCode, 'HOUSE-1');
    expect(snapshot.houses, hasLength(1));
  });
}

http.Response _response(Object result) {
  return http.Response(
    jsonEncode({'code': 200, 'result': result}),
    200,
    headers: const {'content-type': 'application/json'},
  );
}
