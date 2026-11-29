import 'dart:convert';

import 'package:flutter_app/data/models/api_models.dart';
import 'package:flutter_app/data/repositories/auth_repository.dart';
import 'package:flutter_app/data/services/api_client.dart';
import 'package:flutter_app/data/services/cloud_sync_client.dart';
import 'package:flutter_app/data/services/device_info_service.dart';
import 'package:flutter_app/data/services/local_storage_service.dart';
import 'package:flutter_app/domain/models/auto_unlock_settings.dart';
import 'package:flutter_app/domain/models/cloud_sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Future<({AuthRepository repository, int Function() requestCount})>
  createRepository(TokenDataDto token) async {
    SharedPreferences.setMockInitialValues({});
    final storage = await LocalStorageService.create();
    await storage.saveTokenData(token);
    await storage.saveUserMobile('13800138000');
    var requests = 0;
    final client = MockClient((_) async {
      requests += 1;
      return http.Response('{}', 500);
    });
    addTearDown(client.close);
    final api = ZhuzherApiClient(
      storage: storage,
      deviceInfo: const DeviceInfo(model: 'Test Model', osVersion: '1.0'),
      httpClient: client,
    );
    return (
      repository: AuthRepository(apiClient: api, storage: storage),
      requestCount: () => requests,
    );
  }

  test('cached session restore never waits for token refresh', () async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final fixture = await createRepository(
      TokenDataDto(
        accessToken: 'access-token',
        refreshToken: 'refresh-token',
        expires: now + 60,
        expiresIn: 3600,
        userId: 'USER-1',
      ),
    );

    final session = fixture.repository.restoreCachedSession();

    expect(session, isNotNull);
    expect(session!.mobile, '13800138000');
    expect(session.shouldRefresh, isTrue);
    expect(fixture.requestCount(), 0);
  });

  test('expired session without refresh token is cleared', () async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final fixture = await createRepository(
      TokenDataDto(
        accessToken: 'expired-token',
        refreshToken: '',
        expires: now - 1,
        expiresIn: 3600,
        userId: 'USER-1',
      ),
    );

    fixture.repository.restoreCachedSession();
    final session = await fixture.repository.refreshSessionIfNeeded();

    expect(session, isNull);
    expect(fixture.repository.currentSession, isNull);
    expect(fixture.requestCount(), 0);
  });

  group('cloud sync', _cloudSyncTests);
}

const _workerUrl = 'https://worker.example';
const _secret = 'test-only-secret-at-least-32-characters';
const _phone = '13800138000';
const _profile = SharedDeviceProfile(
  deviceUuid: 'shared-device-id',
  model: 'Shared Model',
  osVersion: '16',
);
const _localDevice = DeviceInfo(model: 'Local Model', osVersion: '17');
const _v1 = V1TokenDto(accessToken: 'cloud-v1', refreshToken: '', expires: 0);

int _nowSeconds() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

CloudSessionSnapshot _snapshot({
  int version = 1,
  int expiresIn = 604800,
  V1TokenDto? v1Token = _v1,
}) {
  final now = _nowSeconds();
  return CloudSessionSnapshot(
    version: version,
    updatedAt: now,
    lastRefreshedAt: now,
    lastRefreshStatus: CloudRefreshStatus.ok,
    deviceProfile: _profile,
    token: TokenDataDto(
      accessToken: 'cloud-access-$version',
      refreshToken: 'cloud-refresh-$version',
      expires: now + expiresIn,
      expiresIn: 604800,
      userId: 'cloud-user',
    ),
    v1Token: v1Token,
    cookies: {
      'api.5th.zone': {'sid': 'cloud-cookie-$version'},
      'acs.vankeservice.com': {'acs': 'acs-cookie'},
    },
    mobile: _phone,
    nickname: '云端昵称',
  );
}

CloudPreferencesSnapshot _preferences({int version = 1}) =>
    CloudPreferencesSnapshot(
      version: version,
      updatedAt: _nowSeconds(),
      favoriteDevicesByProject: const {
        'PROJECT-1': ['easygo:NORTH'],
      },
      quickDeviceOrderByProject: const {
        'PROJECT-1': ['easygo:NORTH', 'easygo:SOUTH'],
      },
      doorLocations: {
        'easygo:NORTH': DoorLocation(
          deviceKey: 'easygo:NORTH',
          deviceName: '北门',
          latitude: 25,
          longitude: 121,
          accuracyMeters: 5,
          savedAt: DateTime.utc(2026, 11, 29),
        ),
      },
      disabledDoorLocationKeys: const ['easygo:SOUTH'],
    );

http.Response _json(
  Map<String, dynamic> data, {
  int status = 200,
  Map<String, String> headers = const {},
}) => http.Response.bytes(utf8.encode(jsonEncode(data)), status, headers: headers);

http.Response _sessionResponse(
  CloudSessionSnapshot snapshot, {
  bool? refreshed,
}) => _json({
  'hasSession': true,
  'session': snapshot.toJson(),
  'refreshed': ?refreshed,
});

Future<
  ({
    AuthRepository repository,
    LocalStorageService storage,
    ZhuzherApiClient api,
  })
>
_cloudFixture({
  required MockClientHandler worker,
  MockClientHandler? upstream,
  Future<DeviceInfo> Function()? deviceInfoLoader,
}) async {
  SharedPreferences.setMockInitialValues({});
  final storage = await LocalStorageService.create();
  final upstreamClient = MockClient(
    upstream ??
        (_) async {
          fail('Unexpected Zhuzher request');
        },
  );
  final workerClient = MockClient(worker);
  addTearDown(upstreamClient.close);
  addTearDown(workerClient.close);
  final api = ZhuzherApiClient(
    storage: storage,
    deviceInfo: deviceInfoLoader == null ? _localDevice : null,
    deviceInfoLoader: deviceInfoLoader,
    httpClient: upstreamClient,
  );
  return (
    repository: AuthRepository(
      apiClient: api,
      storage: storage,
      cloudSyncClient: CloudSyncClient(httpClient: workerClient),
    ),
    storage: storage,
    api: api,
  );
}

void _cloudSyncTests() {
  test('connect applies shared profile, tokens, identity, cookies and sync metadata', () async {
    final snapshot = _snapshot(version: 3);
    final upstreamRequests = <http.Request>[];
    final fixture = await _cloudFixture(
      deviceInfoLoader: () async =>
          fail('Shared profile should skip local device info'),
      worker: (request) async {
        expect(request.url.toString(), '$_workerUrl/v1/session');
        expect(request.headers['authorization'], 'Bearer $_secret');
        return _sessionResponse(snapshot);
      },
      upstream: (request) async {
        upstreamRequests.add(request);
        return _json({'code': 200, 'result': _v1.toJson()});
      },
    );
    final localUuid = fixture.storage.getOrCreateDeviceUuid();
    await fixture.storage.saveTokenData(_snapshot(version: 2).token);
    await fixture.storage.saveCookies({
      'api.5th.zone': {'stale': 'local-cookie'},
    });
    fixture.api.reloadCookiesFromStorage();

    final result = await fixture.repository.connectCloudSync(
      workerUrl: ' $_workerUrl/ ',
      secret: ' $_secret ',
    );

    expect(result.outcome, CloudConnectOutcome.connectedWithSession);
    expect(result.session, same(fixture.repository.currentSession));
    expect(result.session?.v1AccessToken, _v1.accessToken);
    expect(result.session?.mobile, _phone);
    expect(result.session?.nickname, snapshot.nickname);
    expect(fixture.repository.isCloudSyncMode, true);
    expect(fixture.storage.getOrCreateDeviceUuid(), localUuid);
    expect(fixture.storage.getEffectiveDeviceUuid(), _profile.deviceUuid);
    expect(
      fixture.storage.getSharedDeviceProfile()?.toJson(),
      _profile.toJson(),
    );
    expect(fixture.storage.getTokenData()?.toJson(), snapshot.token.toJson());
    expect(fixture.storage.loadCookies(), snapshot.cookies);
    final config = fixture.repository.cloudSyncConfig!;
    expect(config.toJson(), result.config.toJson());
    expect(config.syncedVersion, snapshot.version);
    expect(config.lastSyncedAt?.isUtc, true);
    expect(config.lastRefreshStatus, CloudRefreshStatus.ok);
    expect(
      config.lastRefreshedAt,
      DateTime.fromMillisecondsSinceEpoch(
        snapshot.lastRefreshedAt * 1000,
        isUtc: true,
      ),
    );

    await fixture.api.fetchV1Token();
    await fixture.api.reportDeviceTrust(snapshot.token.userId);
    expect(upstreamRequests, hasLength(2));
    for (final request in upstreamRequests) {
      expect(request.headers['x-device-id'], _profile.deviceUuid);
      expect(
        request.headers['user-agent'],
        'Zhuzher-Android-6.0.22-Shared Model-16',
      );
      expect(
        request.headers['authorization'],
        'Bearer ${snapshot.token.accessToken}',
      );
      expect(request.headers['cookie'], 'sid=cloud-cookie-3');
    }
    final trust =
        jsonDecode(upstreamRequests.last.body) as Map<String, dynamic>;
    expect(trust['device_token'], _profile.deviceUuid);
    expect(trust['model'], _profile.model);
    expect(trust['os_version'], _profile.osVersion);
    expect(upstreamRequests.last.headers['x-sign'], isNotEmpty);
  });

  test('connect pulls cloud preferences without changing per-device auto-unlock settings', () async {
    final session = _snapshot(version: 3);
    final preferences = _preferences(version: 4);
    final fixture = await _cloudFixture(
      worker: (request) async {
        if (request.url.path == '/v1/session') return _sessionResponse(session);
        expect(request.url.path, '/v1/preferences');
        return _json({
          'hasPreferences': true,
          'preferences': preferences.toJson(),
        });
      },
    );
    await fixture.storage.saveTokenData(session.token);
    final oldLocation = DoorLocation(
      deviceKey: 'easygo:OLD',
      deviceName: '旧门',
      latitude: 24,
      longitude: 120,
      accuracyMeters: 10,
      savedAt: DateTime.utc(2026, 1, 1),
    );
    await fixture.storage.saveAutoUnlockSettings(
      AutoUnlockSettings(
        enabled: true,
        radiusMeters: 20,
        priority: AutoUnlockPriority.bluetoothFirst,
        doorLocations: {'easygo:OLD': oldLocation},
        disabledDoorLocationKeys: const {'easygo:OLD'},
      ),
    );
    await fixture.storage.saveFavoriteDeviceKeys('PROJECT-1', {'easygo:OLD'});
    await fixture.storage.saveQuickDeviceOrder('PROJECT-1', ['easygo:OLD']);

    final result = await fixture.repository.connectCloudSync(
      workerUrl: _workerUrl,
      secret: _secret,
    );

    expect(result.config.preferencesSyncedVersion, 4);
    expect(
      fixture.storage.getFavoriteDeviceKeys('PROJECT-1'),
      {'easygo:NORTH'},
    );
    expect(
      fixture.storage.getQuickDeviceOrder('PROJECT-1'),
      ['easygo:NORTH', 'easygo:SOUTH'],
    );
    final settings = fixture.storage.getAutoUnlockSettings();
    expect(settings.enabled, true);
    expect(settings.radiusMeters, 20);
    expect(settings.priority, AutoUnlockPriority.bluetoothFirst);
    expect(settings.doorLocations.keys, {'easygo:NORTH'});
    expect(settings.disabledDoorLocationKeys, {'easygo:SOUTH'});
  });

  test('initial cloud login uploads local preference data but no per-device settings', () async {
    final saved = _snapshot(version: 1);
    final uploadedPreferences = <Object?>[];
    final preferenceBodies = <Map<String, dynamic>>[];
    final fixture = await _cloudFixture(
      worker: (request) async {
        if (request.url.path == '/v1/session' && request.method == 'GET') {
          return _json({'hasSession': false});
        }
        if (request.url.path == '/v1/session' && request.method == 'PUT') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          return _json({
            'hasSession': true,
            'session': {
              ...saved.toJson(),
              for (final entry in body.entries)
                if (entry.key != 'expectedVersion') entry.key: entry.value,
            },
          });
        }
        if (request.url.path == '/v1/preferences' && request.method == 'GET') {
          return _json({'hasPreferences': false});
        }
        expect(request.url.path, '/v1/preferences');
        expect(request.method, 'PUT');
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        preferenceBodies.add(body);
        uploadedPreferences.add(body['favoriteDevicesByProject']);
        return _json({
          'hasPreferences': true,
          'preferences': {
            ...body,
            'schemaVersion': 1,
            'version': 1,
            'updatedAt': _nowSeconds(),
          },
        });
      },
      upstream: (request) async {
        switch (request.url.path) {
          case '/linksail/api/mobile/login':
            return _json(
              {'code': 200, 'result': saved.token.toJson()},
              headers: {'set-cookie': 'sid=login-cookie; Path=/'},
            );
          case '/p/v1token':
            return _json({'code': 200, 'result': _v1.toJson()});
          case '/jtouch/api/report/v2':
            return _json({'code': 200});
          default:
            fail('Unexpected upstream path ${request.url.path}');
        }
      },
    );
    await fixture.storage.saveTokenData(saved.token);
    await fixture.storage.saveFavoriteDeviceKeys('PROJECT-1', {'easygo:NORTH'});
    await fixture.storage.saveQuickDeviceOrder('PROJECT-1', ['easygo:NORTH']);
    await fixture.storage.saveAutoUnlockSettings(
      AutoUnlockSettings(
        enabled: true,
        radiusMeters: 20,
        priority: AutoUnlockPriority.bluetoothFirst,
        doorLocations: {'easygo:NORTH': _preferences().doorLocations['easygo:NORTH']!},
        disabledDoorLocationKeys: const {'easygo:SOUTH'},
      ),
    );

    await fixture.repository.initializeCloudSyncWithLogin(
      workerUrl: _workerUrl,
      secret: _secret,
      phone: _phone,
      smsCode: '123456',
    );

    expect(uploadedPreferences, hasLength(1));
    final body = preferenceBodies.single;
    expect(body['favoriteDevicesByProject'], {
      'PROJECT-1': ['easygo:NORTH'],
    });
    expect(body['quickDeviceOrderByProject'], {
      'PROJECT-1': ['easygo:NORTH'],
    });
    expect(body['doorLocations'], isNotEmpty);
    expect(body['disabledDoorLocationKeys'], ['easygo:SOUTH']);
    expect(body.containsKey('enabled'), false);
    expect(body.containsKey('radiusMeters'), false);
    expect(body.containsKey('priority'), false);
    expect(fixture.repository.cloudSyncConfig?.preferencesSyncedVersion, 1);
  });

  test('pushCloudPreferences retries once after a version conflict', () async {
    final session = _snapshot(version: 1);
    final expectedVersions = <int?>[];
    var conflict = true;
    var preferenceGetCount = 0;
    final fixture = await _cloudFixture(
      worker: (request) async {
        if (request.url.path == '/v1/session') return _sessionResponse(session);
        if (request.method == 'GET') {
          preferenceGetCount += 1;
          if (preferenceGetCount == 1) return _json({'hasPreferences': false});
          return _json({
            'hasPreferences': true,
            'preferences': _preferences(version: 5).toJson(),
          });
        }
        expect(request.method, 'PUT');
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expectedVersions.add(body['expectedVersion'] as int?);
        if (conflict) {
          conflict = false;
          return _json({'error': 'version_conflict', 'version': 5}, status: 409);
        }
        return _json({
          'hasPreferences': true,
          'preferences': _preferences(version: 6).toJson(),
        });
      },
    );
    await fixture.repository.connectCloudSync(
      workerUrl: _workerUrl,
      secret: _secret,
    );
    await fixture.storage.saveFavoriteDeviceKeys('PROJECT-1', {'easygo:NORTH'});
    await fixture.repository.pushCloudPreferences();

    expect(expectedVersions, [0, 5]);
    expect(fixture.repository.cloudSyncConfig?.preferencesSyncedVersion, 6);
  });

  for (final uploadFails in [false, true]) {
    test(
      'empty Worker keeps local session and SMS initialization ${uploadFails ? 'cleans up a failed upload' : 'uploads local identity'}',
      () async {
        final saved = _snapshot(version: 1);
        final upstreamPaths = <String>[];
        String? localUuid;
        Map<String, dynamic>? uploaded;
        final fixture = await _cloudFixture(
          worker: (request) async {
            if (request.method == 'GET') return _json({'hasSession': false});
            expect(request.method, 'PUT');
            uploaded = jsonDecode(request.body) as Map<String, dynamic>;
            if (uploadFails) {
              return _json({'error': 'version_conflict'}, status: 409);
            }
            return _json({
              'hasSession': true,
              'session': {
                ...saved.toJson(),
                for (final entry in uploaded!.entries)
                  if (entry.key != 'expectedVersion') entry.key: entry.value,
              },
            });
          },
          upstream: (request) async {
            upstreamPaths.add(request.url.path);
            expect(request.headers['x-device-id'], localUuid);
            expect(
              request.headers['user-agent'],
              'Zhuzher-Android-6.0.22-Local Model-17',
            );
            switch (request.url.path) {
              case '/linksail/api/mobile/login':
                return _json(
                  {'code': 200, 'result': saved.token.toJson()},
                  headers: {'set-cookie': 'sid=login-cookie; Path=/'},
                );
              case '/p/v1token':
                expect(
                  request.headers['authorization'],
                  'Bearer ${saved.token.accessToken}',
                );
                expect(request.headers['cookie'], 'sid=login-cookie');
                return _json({'code': 200, 'result': _v1.toJson()});
              case '/jtouch/api/report/v2':
                return _json({'code': 200});
              default:
                fail('Unexpected upstream path ${request.url.path}');
            }
          },
        );
        localUuid = fixture.storage.getOrCreateDeviceUuid();
        await fixture.storage.saveTokenData(_snapshot(version: 9).token);
        final previous = fixture.repository.restoreCachedSession();
        await fixture.storage.saveSharedDeviceProfile(_profile);

        final empty = await fixture.repository.connectCloudSync(
          workerUrl: _workerUrl,
          secret: _secret,
        );
        expect(empty.outcome, CloudConnectOutcome.connectedEmpty);
        expect(empty.session, isNull);
        expect(fixture.repository.currentSession, same(previous));
        expect(fixture.repository.isCloudSyncMode, false);

        final initialization = fixture.repository.initializeCloudSyncWithLogin(
          workerUrl: _workerUrl,
          secret: _secret,
          phone: _phone,
          smsCode: '123456',
        );
        if (uploadFails) {
          await expectLater(
            initialization,
            throwsA(
              isA<CloudSyncException>().having(
                (error) => error.isVersionConflict,
                'conflict',
                true,
              ),
            ),
          );
          expect(fixture.repository.currentSession, isNull);
          expect(fixture.storage.getTokenData(), isNull);
          expect(fixture.storage.getV1TokenData(), isNull);
          expect(fixture.storage.loadCookies(), isEmpty);
          expect(fixture.storage.getSharedDeviceProfile(), isNull);
          expect(fixture.repository.cloudSyncConfig, isNull);
        } else {
          final session = await initialization;
          expect(session.userId, saved.token.userId);
          expect(session.v1AccessToken, _v1.accessToken);
          expect(fixture.repository.currentSession, same(session));
          expect(
            fixture.storage.getSharedDeviceProfile()?.deviceUuid,
            localUuid,
          );
          expect(fixture.repository.cloudSyncConfig?.syncedVersion, 1);
        }
        expect(upstreamPaths, [
          '/linksail/api/mobile/login',
          '/p/v1token',
          '/jtouch/api/report/v2',
        ]);
        expect(uploaded?['deviceProfile'], {
          'deviceUuid': localUuid,
          'model': _localDevice.model,
          'osVersion': _localDevice.osVersion,
        });
        expect(uploaded?['cookies'], {
          'api.5th.zone': {'sid': 'login-cookie'},
        });
        expect(uploaded?['token'], saved.token.toJson());
        expect(uploaded?['v1Token'], _v1.toJson());
        expect(uploaded?['expectedVersion'], 0);
      },
    );
  }

  test(
    'refresh pulls the Cron result first and clears stale v1 credentials',
    () async {
      var getCount = 0;
      final fresh = _snapshot(version: 2, v1Token: null);
      final fixture = await _cloudFixture(
        worker: (request) async {
          expect(request.method, 'GET');
          if (request.url.path == '/v1/preferences') {
            return _json({'hasPreferences': false});
          }
          getCount++;
          if (getCount == 1) return _sessionResponse(_snapshot(expiresIn: 60));
          expect(request.headers['if-none-match'], '"1"');
          return _sessionResponse(fresh);
        },
      );
      await fixture.repository.connectCloudSync(
        workerUrl: _workerUrl,
        secret: _secret,
      );
      final session = await fixture.repository.refreshSessionIfNeeded();
      expect(getCount, 2);
      expect(session?.accessToken, fresh.token.accessToken);
      expect(session?.v1AccessToken, isNull);
      expect(fixture.storage.getV1TokenData(), isNull);
      expect(fixture.repository.cloudSyncConfig?.syncedVersion, 2);
    },
  );

  test(
    'near-expiry session delegates refresh to the Worker after conditional GET',
    () async {
      final workerCalls = <String>[];
      final fresh = _snapshot(version: 2);
      final fixture = await _cloudFixture(
        worker: (request) async {
          workerCalls.add('${request.method} ${request.url.path}');
          if (request.url.path == '/v1/preferences') {
            return _json({'hasPreferences': false});
          }
          if (workerCalls.length == 1) {
            return _sessionResponse(_snapshot(expiresIn: 60));
          }
          if (request.method == 'GET') {
            expect(request.headers['if-none-match'], '"1"');
            return http.Response('', 304);
          }
          return _sessionResponse(fresh, refreshed: true);
        },
      );
      await fixture.repository.connectCloudSync(
        workerUrl: _workerUrl,
        secret: _secret,
      );
      final session = await fixture.repository.refreshSessionIfNeeded();
      expect(workerCalls, [
        'GET /v1/session',
        'GET /v1/preferences',
        'GET /v1/session',
        'POST /v1/session/refresh',
      ]);
      expect(session?.accessToken, fresh.token.accessToken);
      expect(
        fixture.storage.getTokenData()?.accessToken,
        fresh.token.accessToken,
      );
      expect(fixture.repository.cloudSyncConfig?.syncedVersion, 2);
    },
  );

  for (final expired in [false, true]) {
    test(
      'Worker refresh failure ${expired ? 'clears the expired session' : 'keeps a still-valid session'}',
      () async {
        final snapshot = _snapshot(expiresIn: expired ? -1 : 3600);
        final fixture = await _cloudFixture(
          worker: (request) async {
            if (request.method == 'POST') {
              return _json({
                'error': 'upstream_refresh_failed',
                'code': 700,
              }, status: 502);
            }
            if (request.url.path == '/v1/preferences') {
              return _json({'hasPreferences': false});
            }
            if (request.headers.containsKey('if-none-match')) {
              return http.Response('', 304);
            }
            return _sessionResponse(snapshot);
          },
        );
        final connection = await fixture.repository.connectCloudSync(
          workerUrl: _workerUrl,
          secret: _secret,
        );
        final session = await fixture.repository.refreshSessionIfNeeded();
        expect(session, expired ? isNull : same(connection.session));
        expect(
          fixture.storage.getTokenData()?.accessToken,
          expired ? isNull : snapshot.token.accessToken,
        );
        expect(
          fixture.repository.cloudSyncConfig?.lastRefreshStatus,
          CloudRefreshStatus.failed,
        );
        expect(fixture.repository.cloudSyncConfig?.lastRefreshErrorCode, 700);
      },
    );
  }

  test(
    'conditional sync tolerates auth errors and forced sync observes deletion',
    () async {
      var status = 200;
      var empty = false;
      final paths = <http.Request>[];
      final fixture = await _cloudFixture(
        worker: (request) async {
          paths.add(request);
          if (status != 200) return http.Response('', status);
          return empty
              ? _json({'hasSession': false})
              : _sessionResponse(_snapshot());
        },
      );
      final result = await fixture.repository.connectCloudSync(
        workerUrl: _workerUrl,
        secret: _secret,
      );
      status = 404;
      expect(await fixture.repository.syncCloudSession(), same(result.session));
      expect(paths.last.headers['if-none-match'], '"1"');
      await expectLater(
        fixture.repository.syncCloudSession(throwOnError: true),
        throwsA(
          isA<CloudSyncException>().having(
            (e) => e.isAuthOrNotFound,
            'auth error',
            true,
          ),
        ),
      );
      status = 200;
      empty = true;
      expect(await fixture.repository.syncCloudSession(force: true), isNull);
      expect(paths.last.headers.containsKey('if-none-match'), false);
      expect(fixture.repository.isCloudSyncMode, false);
      expect(fixture.repository.currentSession, isNull);
      expect(fixture.storage.getTokenData(), isNull);
      expect(fixture.storage.getSharedDeviceProfile(), isNull);
      expect(fixture.storage.loadCookies(), isEmpty);
    },
  );

  test(
    'local-only cloud logout never calls Zhuzher logout or Worker DELETE',
    () async {
      final workerMethods = <String>[];
      final upstreamCalls = <String>[];
      final fixture = await _cloudFixture(
        worker: (request) async {
          workerMethods.add(request.method);
          if (request.url.path == '/v1/preferences') {
            return _json({'hasPreferences': false});
          }
          return _sessionResponse(_snapshot());
        },
        upstream: (request) async {
          upstreamCalls.add(request.url.path);
          return _json({'code': 200});
        },
      );
      await fixture.repository.connectCloudSync(
        workerUrl: _workerUrl,
        secret: _secret,
      );
      await fixture.repository.logout();
      expect(workerMethods, ['GET', 'GET']);
      expect(upstreamCalls, isEmpty);
      expect(fixture.repository.currentSession, isNull);
      expect(fixture.repository.cloudSyncConfig, isNull);
      expect(fixture.storage.getTokenData(), isNull);
      expect(fixture.storage.getSharedDeviceProfile(), isNull);
      expect(fixture.storage.loadCookies(), isEmpty);
    },
  );

  test(
    'global logout revokes upstream, surfaces Worker failure and allows retry',
    () async {
      final calls = <String>[];
      var deleteStatus = 500;
      final fixture = await _cloudFixture(
        worker: (request) async {
          calls.add('worker ${request.method}');
          if (request.url.path == '/v1/preferences') {
            return _json({'hasPreferences': false});
          }
          return request.method == 'DELETE'
              ? http.Response('', deleteStatus)
              : _sessionResponse(_snapshot());
        },
        upstream: (request) async {
          calls.add(request.url.path);
          return _json({'code': 200});
        },
      );
      await fixture.repository.connectCloudSync(
        workerUrl: _workerUrl,
        secret: _secret,
      );
      Future<void> logout() => fixture.repository.logout(
        scope: CloudLogoutScope.clearCloudAndLogout,
      );

      await expectLater(
        logout(),
        throwsA(isA<CloudSyncException>().having((e) => e.code, 'code', 500)),
      );
      expect(fixture.repository.isCloudSyncMode, true);
      expect(fixture.repository.currentSession, isNotNull);
      deleteStatus = 204;
      await logout();
      expect(calls, [
        'worker GET',
        'worker GET',
        '/linksail/api/logout',
        'worker DELETE',
        '/linksail/api/logout',
        'worker DELETE',
      ]);
      expect(fixture.repository.currentSession, isNull);
      expect(fixture.repository.cloudSyncConfig, isNull);
      expect(fixture.storage.getTokenData(), isNull);
    },
  );
}
