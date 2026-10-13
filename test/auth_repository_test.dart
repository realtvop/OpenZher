import 'package:flutter_app/data/models/api_models.dart';
import 'package:flutter_app/data/repositories/auth_repository.dart';
import 'package:flutter_app/data/services/api_client.dart';
import 'package:flutter_app/data/services/device_info_service.dart';
import 'package:flutter_app/data/services/local_storage_service.dart';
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
}
