import 'dart:async';
import 'dart:convert';

import 'package:flutter_app/data/models/api_models.dart';
import 'package:flutter_app/data/repositories/access_repository.dart';
import 'package:flutter_app/data/services/api_client.dart';
import 'package:flutter_app/data/services/ble_door_service.dart';
import 'package:flutter_app/data/services/device_info_service.dart';
import 'package:flutter_app/data/services/local_storage_service.dart';
import 'package:flutter_app/domain/models/house_info.dart';
import 'package:flutter_app/domain/models/qr_pass.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('dashboard provides QR context before door requests finish', () async {
    final storage = await _createStorage();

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
      if (request.url.path.endsWith('/ymt/v1/user')) {
        return Future.value(_response({'open_door_code': 'zze://cold'}));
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

    final qrPass = Completer<QrPass>();
    String? qrHouseCode;
    final dashboardFuture = repository.loadDashboard(
      onQrContextReady: (house, _) => qrHouseCode = house.houseCode,
      onQrRefreshReady: (_, _, refresh) => qrPass.complete(refresh()),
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
    expect((await qrPass.future).payload, 'zze://cold');
    expect(doorsResponse.isCompleted, isFalse);

    doorsResponse.complete(_response(<dynamic>[]));
    final snapshot = await dashboardFuture;

    expect(snapshot.currentHouse.houseCode, 'HOUSE-1');
    expect(snapshot.houses, hasLength(1));
  });

  for (final changed in [false, true]) {
    test(
      changed
          ? 'warm dashboard discards requests for changed house, street and mobile'
          : 'warm dashboard starts all seven requests before user detail returns',
      () async {
        final storage = await _createStorage();
        const house = HouseInfo(
          houseCode: 'HOUSE-1',
          houseName: 'House 1',
          buildingCode: 'BUILDING-1',
          buildingName: 'Building 1',
          projectCode: 'PROJECT-1',
          projectName: 'Project 1',
          streetCode: 'STREET-1',
        );
        await storage.saveAccessMetadata(
          currentHouse: house,
          houses: [house],
          devices: [],
          podConfig: const PodConfigDto(),
          userMobile: '13800138000',
          userDisplayName: 'User',
        );
        await storage.saveCachedQrCode('PROJECT-1', 'zze://cached');

        final detailResponse = Completer<http.Response>();
        final requests = <http.Request>[];
        final firstRound = Completer<void>();
        final client = MockClient((request) async {
          requests.add(request);
          if (requests.length == 7) firstRound.complete();

          final path = request.url.path;
          final projectCode = request.headers['zhuzher-project-code'];
          if (path.endsWith('/zhuzher/user/detail')) {
            return detailResponse.future;
          }
          if (path.contains('/project/houses/')) return _response([]);
          if (path.endsWith('/flowersea/app/config')) return _response({});
          if (path.endsWith('/entrance/v1/devices')) {
            return _response({'yunding': <dynamic>[]});
          }
          if (path.endsWith('/reserve/getAuthList')) return _response([]);
          if (path.endsWith('/ymt/v1/user')) {
            return _response({'open_door_code': 'zze://$projectCode'});
          }
          if (path.endsWith('/open/v2/devices')) {
            return _response([
              {'deviceCode': 'DOOR-$projectCode'},
            ]);
          }
          fail('Unexpected startup request: ${request.url}');
        });
        addTearDown(client.close);
        final repository = AccessRepository(
          apiClient: ZhuzherApiClient(
            storage: storage,
            deviceInfo: const DeviceInfo(model: 'Test', osVersion: '1'),
            httpClient: client,
          ),
          storage: storage,
          bleService: BleDoorService(),
        );

        final qrPass = Completer<QrPass>();
        final future = repository.loadDashboard(
          onQrRefreshReady: (_, _, refresh) => qrPass.complete(refresh()),
        );
        await firstRound.future.timeout(const Duration(seconds: 1));
        expect(
          requests.map((request) => request.url.path),
          unorderedEquals([
            '/p/chaos/snare/api/zhuzher/user/detail',
            '/p/chaos/snare/api/zhuzher/project/houses/PROJECT-1',
            '/p/chaos/flowersea/app/config',
            '/p/chaos/spass/api/open/v2/devices',
            '/p/chaos/fd/api/entrance/v1/devices',
            '/acs-app-api/appi/busi/reserve/getAuthList',
            '/p/chaos/chaos/api/ymt/v1/user',
          ]),
        );
        expect(qrPass.isCompleted, isFalse);
        expect(storage.getCachedQrCode('PROJECT-1'), 'zze://cached');

        final suffix = changed ? 2 : 1;
        final mobile = changed ? '13800138001' : '13800138000';
        detailResponse.complete(
          _response({
            'id': 'USER-1',
            'mobile': mobile,
            'mainHouseCode': 'HOUSE-$suffix',
            'mainBuidingCode': 'BUILDING-$suffix',
            'mainProjectCode': 'PROJECT-$suffix',
            'mainStreetCode': 'STREET-$suffix',
          }),
        );

        final snapshot = await future;
        expect(snapshot.currentHouse.houseCode, 'HOUSE-$suffix');
        expect(snapshot.userMobile, mobile);
        expect(snapshot.devices.single.code, 'DOOR-PROJECT-$suffix');
        expect((await qrPass.future).payload, 'zze://PROJECT-$suffix');
        expect(requests, hasLength(changed ? 13 : 7));
        if (changed) {
          final retryRequests = requests.skip(7);
          for (final request in retryRequests) {
            expect(request.headers['zhuzher-project-code'], 'PROJECT-2');
            expect(request.headers['zhuzher-street-code'], 'STREET-2');
          }
          final acs = retryRequests.singleWhere(
            (request) => request.url.path.endsWith('/reserve/getAuthList'),
          );
          expect(jsonDecode(acs.body), {
            'projectCode': 'PROJECT-2',
            'propertyCode': 'HOUSE-2',
            'userName': mobile,
          });
          expect(storage.getCachedQrCode('PROJECT-1'), 'zze://cached');
        }
      },
    );
  }
}

Future<LocalStorageService> _createStorage() async {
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
  return storage;
}

http.Response _response(Object result) {
  return http.Response(
    jsonEncode({'code': 200, 'result': result}),
    200,
    headers: const {'content-type': 'application/json'},
  );
}
