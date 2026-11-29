import 'dart:convert';

import 'package:flutter_app/data/models/api_models.dart';
import 'package:flutter_app/data/services/cloud_sync_client.dart';
import 'package:flutter_app/domain/models/auto_unlock_settings.dart';
import 'package:flutter_app/domain/models/cloud_sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _secret = 'test-only-secret-at-least-32-characters';
const _workerUrl = 'https://worker.example';
const _snapshot = CloudSessionSnapshot(
  version: 5,
  updatedAt: 1764340000,
  lastRefreshedAt: 1764340000,
  lastRefreshStatus: CloudRefreshStatus.ok,
  deviceProfile: SharedDeviceProfile(
    deviceUuid: 'shared-device',
    model: 'Test Model',
    osVersion: '1.0',
  ),
  token: TokenDataDto(
    accessToken: 'access',
    refreshToken: 'refresh',
    expires: 1764944800,
    expiresIn: 604800,
    userId: 'user',
  ),
  v1Token: V1TokenDto(accessToken: 'v1', refreshToken: '', expires: 0),
  cookies: {
    'api.5th.zone': {'sid': 'cookie'},
    'acs.vankeservice.com': {'acs': 'cookie'},
  },
  mobile: '13800138000',
  nickname: '昵称',
);

final _preferences = CloudPreferencesSnapshot(
  version: 7,
  updatedAt: 1764340000,
  favoriteDevicesByProject: {
    'PROJECT-1': ['easygo:NORTH'],
  },
  quickDeviceOrderByProject: {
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
  disabledDoorLocationKeys: ['easygo:SOUTH'],
);

http.Response _jsonResponse(Map<String, dynamic> json, [int status = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(json)), status);

void main() {
  CloudSyncClient makeClient(
    MockClientHandler handler, {
    bool allowInsecureLoopback = false,
  }) {
    final httpClient = MockClient(handler);
    addTearDown(httpClient.close);
    return CloudSyncClient(
      httpClient: httpClient,
      allowInsecureLoopback: allowInsecureLoopback,
    );
  }

  test(
    'invalid URL or short secret is rejected before any HTTP request',
    () async {
      final client = makeClient(
        (_) async => throw StateError('Unexpected request'),
      );
      for (final url in [
        'http://worker.example',
        'http://localhost:8787',
        'https://',
        'https://user:pass@worker.example',
        'https://@worker.example',
        'https://worker.example/?',
        'https://worker.example/?secret=unsafe',
        'https://worker.example/#',
        'https://worker.example/#ref',
      ]) {
        await expectLater(
          client.fetchSession(workerUrl: url, secret: _secret),
          throwsA(isA<CloudSyncException>().having((e) => e.code, 'code', 400)),
        );
      }
      await expectLater(
        client.deleteSession(workerUrl: _workerUrl, secret: ' ${'x' * 31} '),
        throwsA(isA<CloudSyncException>().having((e) => e.code, 'code', 400)),
      );
    },
  );

  test(
    'insecure loopback requires explicit opt-in and an exact host',
    () async {
      final client = makeClient((request) async {
        expect(request.url.scheme, 'http');
        expect(request.url.path, '/v1/session');
        return _jsonResponse({'hasSession': false});
      }, allowInsecureLoopback: true);
      for (final host in ['localhost', '127.0.0.1']) {
        final result = await client.fetchSession(
          workerUrl: 'http://$host:8787/',
          secret: _secret,
        );
        expect(result.hasSession, false);
      }
      for (final url in [
        'http://localhost.evil.example:8787',
        'http://[::1]:8787',
        'http://localhost:8787/?query=1',
      ]) {
        await expectLater(
          client.fetchSession(workerUrl: url, secret: _secret),
          throwsA(isA<CloudSyncException>()),
        );
      }
    },
  );

  test(
    'fetch normalizes base path and sends only Bearer, Accept and ETag',
    () async {
      late http.Request sent;
      final client = makeClient((request) async {
        sent = request;
        return http.Response('', 304);
      });
      final result = await client.fetchSession(
        workerUrl: ' https://WORKER.example:8443/prefix/// ',
        secret: ' $_secret ',
        ifNoneMatchVersion: 5,
      );
      expect(result.isNotModified, true);
      expect(result.snapshot, isNull);
      expect(sent.method, 'GET');
      expect(
        sent.url.toString(),
        'https://worker.example:8443/prefix/v1/session',
      );
      expect(sent.url.hasQuery, false);
      expect(sent.followRedirects, false);
      expect(
        sent.headers.map((name, value) => MapEntry(name.toLowerCase(), value)),
        {
          'authorization': 'Bearer $_secret',
          'accept': 'application/json',
          'if-none-match': '"5"',
        },
      );
      expect(sent.body, isEmpty);
    },
  );

  test(
    'extracts 200 empty or round-trips a complete Worker snapshot',
    () async {
      var empty = true;
      final client = makeClient((_) async {
        return _jsonResponse(
          empty
              ? {'hasSession': false}
              : {'hasSession': true, 'session': _snapshot.toJson()},
        );
      });
      final first = await client.fetchSession(
        workerUrl: _workerUrl,
        secret: _secret,
      );
      expect(first.isNotModified, false);
      expect(first.hasSession, false);
      empty = false;
      final second = await client.fetchSession(
        workerUrl: _workerUrl,
        secret: _secret,
      );
      expect(second.hasSession, true);
      expect(second.snapshot?.toJson(), _snapshot.toJson());
    },
  );

  test(
    'PUT sends only allowlisted payload and maps conflict and auth errors',
    () async {
      var status = 200;
      final client = makeClient((request) async {
        expect(request.method, 'PUT');
        expect(request.url.path, '/v1/session');
        expect(request.headers['authorization'], 'Bearer $_secret');
        expect(
          request.headers['content-type'],
          'application/json; charset=UTF-8',
        );
        expect(jsonDecode(request.body), {
          'deviceProfile': _snapshot.deviceProfile.toJson(),
          'token': _snapshot.token.toJson(),
          'v1Token': _snapshot.v1Token!.toJson(),
          'cookies': _snapshot.cookies,
          'mobile': _snapshot.mobile,
          'nickname': _snapshot.nickname,
          'expectedVersion': 4,
        });
        return status == 200
            ? _jsonResponse({'hasSession': true, 'session': _snapshot.toJson()})
            : _jsonResponse({'error': 'opaque', 'version': 7}, status);
      });
      Future<CloudSessionSnapshot> put() => client.putSession(
        workerUrl: _workerUrl,
        secret: _secret,
        snapshot: _snapshot,
        expectedVersion: 4,
      );
      expect((await put()).version, 5);
      status = 409;
      await expectLater(
        put(),
        throwsA(
          isA<CloudSyncException>()
              .having((e) => e.code, 'code', 409)
              .having((e) => e.isVersionConflict, 'isVersionConflict', true),
        ),
      );
      status = 404;
      await expectLater(
        put(),
        throwsA(
          isA<CloudSyncException>().having(
            (e) => e.isAuthOrNotFound,
            'isAuthOrNotFound',
            true,
          ),
        ),
      );
    },
  );

  test('fetches empty, preferences, conditional 304, and maps 404', () async {
    var mode = 0;
    final client = makeClient((request) async {
      expect(request.method, 'GET');
      expect(request.url.path, '/v1/preferences');
      expect(request.headers['authorization'], 'Bearer $_secret');
      if (mode == 0) return _jsonResponse({'hasPreferences': false});
      if (mode == 1) {
        expect(request.headers['if-none-match'], isNull);
        return _jsonResponse({
          'hasPreferences': true,
          'preferences': _preferences.toJson(),
        });
      }
      if (mode == 2) {
        expect(request.headers['if-none-match'], '"7"');
        return http.Response('', 304);
      }
      return http.Response('', 404);
    });

    final empty = await client.fetchPreferences(
      workerUrl: _workerUrl,
      secret: _secret,
    );
    expect(empty.hasPreferences, false);
    mode = 1;
    final found = await client.fetchPreferences(
      workerUrl: _workerUrl,
      secret: _secret,
    );
    expect(found.snapshot?.toJson(), _preferences.toJson());
    mode = 2;
    final notModified = await client.fetchPreferences(
      workerUrl: _workerUrl,
      secret: _secret,
      ifNoneMatchVersion: 7,
    );
    expect(notModified.isNotModified, true);
    mode = 3;
    await expectLater(
      client.fetchPreferences(workerUrl: _workerUrl, secret: _secret),
      throwsA(
        isA<CloudSyncException>().having(
          (error) => error.isAuthOrNotFound,
          'auth or not found',
          true,
        ),
      ),
    );
  });

  test('PUTs and deletes preferences, including version conflicts', () async {
    var status = 200;
    final client = makeClient((request) async {
      expect(request.url.path, '/v1/preferences');
      expect(request.headers['authorization'], 'Bearer $_secret');
      if (request.method == 'PUT') {
        expect(jsonDecode(request.body), {
          'favoriteDevicesByProject': _preferences.favoriteDevicesByProject,
          'quickDeviceOrderByProject': _preferences.quickDeviceOrderByProject,
          'doorLocations': {
            'easygo:NORTH': _preferences.doorLocations['easygo:NORTH']!
                .toJson(),
          },
          'disabledDoorLocationKeys': _preferences.disabledDoorLocationKeys,
          'expectedVersion': 6,
        });
        return status == 200
            ? _jsonResponse({
                'hasPreferences': true,
                'preferences': _preferences.toJson(),
              })
            : _jsonResponse({
                'error': 'version_conflict',
                'version': 8,
              }, status);
      }
      expect(request.method, 'DELETE');
      return http.Response('', status == 200 ? 200 : 204);
    });

    final saved = await client.putPreferences(
      workerUrl: _workerUrl,
      secret: _secret,
      snapshot: _preferences,
      expectedVersion: 6,
    );
    expect(saved.toJson(), _preferences.toJson());
    status = 409;
    await expectLater(
      client.putPreferences(
        workerUrl: _workerUrl,
        secret: _secret,
        snapshot: _preferences,
        expectedVersion: 6,
      ),
      throwsA(
        isA<CloudSyncException>()
            .having((error) => error.code, 'code', 409)
            .having((error) => error.isVersionConflict, 'conflict', true),
      ),
    );
    await client.deletePreferences(workerUrl: _workerUrl, secret: _secret);
  });

  test('fetch normalizes 401, 403 and bare 404 into one auth error', () async {
    for (final status in [401, 403, 404]) {
      final client = makeClient((_) async => http.Response('', status));
      await expectLater(
        client.fetchSession(workerUrl: _workerUrl, secret: _secret),
        throwsA(
          isA<CloudSyncException>()
              .having((e) => e.code, 'code', 404)
              .having((e) => e.isAuthOrNotFound, 'isAuthOrNotFound', true)
              .having((e) => e.message, 'message', '无法连接 Worker 或访问密钥无效'),
        ),
      );
    }
  });

  test(
    'refresh parses success and 502 without echoing the upstream response',
    () async {
      var fail = false;
      final client = makeClient((request) async {
        expect(request.method, 'POST');
        expect(request.url.path, '/v1/session/refresh');
        expect(request.body, isEmpty);
        return fail
            ? _jsonResponse({
                'error': 'upstream_refresh_failed',
                'code': 999001,
                'message': 'sensitive raw detail',
              }, 502)
            : _jsonResponse({
                'hasSession': true,
                'refreshed': false,
                'session': _snapshot.toJson(),
              });
      });
      final result = await client.refreshSession(
        workerUrl: _workerUrl,
        secret: _secret,
      );
      expect(result.refreshed, false);
      expect(result.session.version, 5);
      fail = true;
      await expectLater(
        client.refreshSession(workerUrl: _workerUrl, secret: _secret),
        throwsA(
          isA<CloudSyncException>()
              .having((e) => e.code, 'code', 999001)
              .having(
                (e) => e.toString(),
                'error',
                isNot(contains('raw detail')),
              ),
        ),
      );
    },
  );

  test(
    'delete accepts 204 and 200, and Worker redirects are disabled',
    () async {
      var status = 204;
      final client = makeClient((request) async {
        expect(request.followRedirects, false);
        expect(request.method, 'DELETE');
        expect(request.url.path, '/v1/session');
        expect(request.body, isEmpty);
        return http.Response(
          '',
          status,
          headers: {'location': 'https://other.example'},
        );
      });
      await client.deleteSession(workerUrl: _workerUrl, secret: _secret);
      status = 200;
      await client.deleteSession(workerUrl: _workerUrl, secret: _secret);
      status = 307;
      await expectLater(
        client.deleteSession(workerUrl: _workerUrl, secret: _secret),
        throwsA(isA<CloudSyncException>().having((e) => e.code, 'code', 307)),
      );
    },
  );

  test(
    'pairing JSON validates both fields and normalizes the URL and secret',
    () {
      final config = CloudSyncConfig(
        workerUrl: ' https://WORKER.example:8443/sync/// ',
        secret: ' $_secret ',
      );
      const url = 'https://worker.example:8443/sync';
      expect(config.workerUrl, url);
      expect(config.workerHost, 'worker.example');
      expect(jsonDecode(config.toPairingJson()), {
        'url': url,
        'secret': _secret,
      });
      expect(CloudSyncConfig.tryParsePairingInput(config.toPairingJson()), (
        workerUrl: url,
        secret: _secret,
      ));
      for (final input in [
        'not json',
        '[]',
        '{"url":"$_workerUrl"}',
        '{"url":"$_workerUrl","secret":"short"}',
        '{"url":"$_workerUrl","secret":123}',
        '{"url":"http://localhost","secret":"$_secret"}',
        '{"url":"$_workerUrl?secret=unsafe","secret":"$_secret"}',
        '{"url":"$_workerUrl#fragment","secret":"$_secret"}',
      ]) {
        expect(CloudSyncConfig.tryParsePairingInput(input), isNull);
      }
    },
  );
}
