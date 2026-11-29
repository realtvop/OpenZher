import '../../domain/models/cloud_sync.dart';
import '../../domain/models/user_session.dart';
import '../services/api_client.dart';
import '../services/cloud_sync_client.dart';
import '../services/local_storage_service.dart';

class AuthRepository {
  final ZhuzherApiClient _apiClient;
  final LocalStorageService _storage;
  final CloudSyncClient _cloudSyncClient;

  UserSession? _currentSession;
  Future<void> _sessionOperation = Future.value();
  Future<void> _preferencesOperation = Future.value();
  Future<UserSession?>? _sessionRefresh;

  AuthRepository({
    required ZhuzherApiClient apiClient,
    required LocalStorageService storage,
    CloudSyncClient? cloudSyncClient,
  }) : _apiClient = apiClient,
       _storage = storage,
       _cloudSyncClient = cloudSyncClient ?? CloudSyncClient();

  UserSession? get currentSession => _currentSession;
  bool get isCloudSyncMode => _storage.isCloudSyncEnabled;
  CloudSyncConfig? get cloudSyncConfig => _storage.getCloudSyncConfig();

  Future<T> _runSessionOperation<T>(Future<T> Function() operation) {
    final result = _sessionOperation.then((_) => operation());
    _sessionOperation = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<T> _runPreferencesOperation<T>(Future<T> Function() operation) {
    final result = _preferencesOperation.then((_) => operation());
    _preferencesOperation = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  /// Restores persisted session state without performing network I/O.
  ///
  /// Callers can use a still-valid token immediately during cold start and
  /// refresh it after the first frame instead of holding the launch screen on
  /// a network request.
  UserSession? restoreCachedSession() {
    final savedToken = _storage.getTokenData();
    if (savedToken == null || savedToken.accessToken.isEmpty) {
      _currentSession = null;
      return null;
    }

    final v1Token = _storage.getV1TokenData();
    _currentSession = savedToken.toDomain(
      v1AccessToken: v1Token?.accessToken,
      mobile: _storage.getUserMobile(),
      nickname: _storage.getUserNickname(),
    );
    return _currentSession;
  }

  /// Restores persisted session and refreshes token if approaching expiry (§3.3).
  Future<UserSession?> restoreSession() async {
    restoreCachedSession();
    return refreshSessionIfNeeded();
  }

  /// Refreshes the current session only when it is close to expiry.
  Future<UserSession?> refreshSessionIfNeeded() {
    return _sessionRefresh ??=
        _runSessionOperation(() async {
          try {
            final refreshed = isCloudSyncMode
                ? await _refreshCloudSessionIfNeeded()
                : await _refreshLocalSessionIfNeeded();
            if (refreshed != null &&
                !refreshed.isExpired &&
                refreshed.accessToken.isNotEmpty) {
              return refreshed;
            }
          } catch (_) {
            final session = _currentSession;
            if (session != null && !session.isExpired) return session;
          }

          if (_currentSession != null) await _clearLocalSession();
          return null;
        }).whenComplete(() {
          _sessionRefresh = null;
        });
  }

  Future<UserSession?> _refreshLocalSessionIfNeeded() async {
    final session = _currentSession;
    if (session == null || !session.shouldRefresh) return session;
    if (session.refreshToken.isEmpty) return session;

    final refreshed = await _apiClient.refreshAccessToken(session.refreshToken);
    final refreshedSession = refreshed.toDomain(
      v1AccessToken: _storage.getV1TokenData()?.accessToken,
      mobile: _storage.getUserMobile(),
      nickname: _storage.getUserNickname(),
    );
    if (refreshedSession.isExpired || refreshedSession.accessToken.isEmpty) {
      return null;
    }
    await _storage.saveTokenData(refreshed);
    return _currentSession = refreshedSession;
  }

  /// §2.2 Send SMS verification code.
  Future<void> sendSmsCode(String phone) async {
    await _apiClient.sendSmsCode(phone: phone);
  }

  /// §2.3 & §2.4 Login with phone + SMS code, save v3 token, fetch v1 token, and report device.
  Future<UserSession> login({required String phone, required String smsCode}) =>
      _runSessionOperation(() async {
        if (isCloudSyncMode) await _clearCloudSession();
        return _currentSession = await _login(phone: phone, smsCode: smsCode);
      });

  Future<UserSession> _login({
    required String phone,
    required String smsCode,
  }) async {
    final tokenDto = await _apiClient.loginWithMobile(
      phone: phone,
      captcha: smsCode,
    );
    await _storage.saveTokenData(tokenDto);
    await _storage.saveUserMobile(phone.trim());

    String? v1Access;
    try {
      final v1Dto = await _apiClient.fetchV1Token();
      await _storage.saveV1TokenData(v1Dto);
      v1Access = v1Dto.accessToken;
    } catch (_) {
      // Non-fatal if v1Token fails on some accounts
    }

    try {
      await _apiClient.reportDeviceTrust(tokenDto.userId);
    } catch (_) {
      // Non-fatal telemetry report
    }

    return tokenDto.toDomain(v1AccessToken: v1Access, mobile: phone.trim());
  }

  Future<CloudConnectResult> connectCloudSync({
    required String workerUrl,
    required String secret,
  }) => _runSessionOperation(() async {
    final config = _validatedConfig(workerUrl, secret);
    final result = await _cloudSyncClient.fetchSession(
      workerUrl: config.workerUrl,
      secret: config.secret,
    );
    final snapshot = result.snapshot;
    if (snapshot == null) {
      return CloudConnectResult(
        outcome: CloudConnectOutcome.connectedEmpty,
        config: config,
      );
    }
    final savedConfig = _configForSnapshot(config, snapshot);
    final session = await _applyCloudSnapshot(snapshot, savedConfig);
    try {
      await syncCloudPreferences(force: true);
    } catch (_) {
      // Session connection remains usable when preference sync is unavailable.
    }
    return CloudConnectResult(
      outcome: CloudConnectOutcome.connectedWithSession,
      config: cloudSyncConfig ?? savedConfig,
      session: session,
    );
  });

  Future<UserSession> initializeCloudSyncWithLogin({
    required String workerUrl,
    required String secret,
    required String phone,
    required String smsCode,
  }) => _runSessionOperation(() async {
    final config = _validatedConfig(workerUrl, secret);
    final previousUserId = _storage.getTokenData()?.userId;
    await _storage.clearSharedDeviceProfile();
    try {
      final session = await _login(phone: phone, smsCode: smsCode);
      final deviceInfo = await _apiClient.loadLocalDeviceInfo();
      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final snapshot = CloudSessionSnapshot(
        version: 0,
        updatedAt: nowSec,
        lastRefreshedAt: nowSec,
        lastRefreshStatus: CloudRefreshStatus.ok,
        deviceProfile: SharedDeviceProfile(
          deviceUuid: _storage.getOrCreateDeviceUuid(),
          model: deviceInfo.model,
          osVersion: deviceInfo.osVersion,
        ),
        token: _storage.getTokenData()!,
        v1Token: session.v1AccessToken == null
            ? null
            : _storage.getV1TokenData(),
        cookies: _storage.loadCookies(),
        mobile: phone.trim(),
        nickname: previousUserId == session.userId
            ? _storage.getUserNickname()
            : '',
      );
      final saved = await _cloudSyncClient.putSession(
        workerUrl: config.workerUrl,
        secret: config.secret,
        snapshot: snapshot,
        expectedVersion: 0,
      );
      final applied = await _applyCloudSnapshot(
        saved,
        _configForSnapshot(config, saved),
        previousUserId: previousUserId ?? '',
      );
      try {
        await syncCloudPreferences(force: true);
      } catch (_) {
        // The session is initialized even when preference sync is unavailable.
      }
      return applied;
    } catch (_) {
      try {
        await _storage.clearSession();
      } finally {
        _apiClient.reloadCookiesFromStorage();
        _currentSession = null;
      }
      rethrow;
    }
  });

  Future<UserSession?> syncCloudSession({
    bool force = false,
    bool throwOnError = false,
  }) => _runSessionOperation(
    () => _syncCloudSession(force: force, throwOnError: throwOnError),
  );

  Future<bool> syncCloudPreferences({
    bool force = false,
    bool throwOnError = false,
  }) => _runPreferencesOperation(
    () => _syncCloudPreferences(force: force, throwOnError: throwOnError),
  );

  Future<bool> _syncCloudPreferences({
    required bool force,
    required bool throwOnError,
  }) async {
    final config = cloudSyncConfig;
    if (!isCloudSyncMode || config == null) return false;

    try {
      final result = await _cloudSyncClient.fetchPreferences(
        workerUrl: config.workerUrl,
        secret: config.secret,
        ifNoneMatchVersion: force ? null : config.preferencesSyncedVersion,
      );
      if (result.isNotModified) return false;

      final snapshot = result.snapshot;
      if (snapshot == null) {
        final local = _storage.readLocalCloudPreferences();
        if (!local.isEmpty) {
          final saved = await _cloudSyncClient.putPreferences(
            workerUrl: config.workerUrl,
            secret: config.secret,
            snapshot: local,
            expectedVersion: 0,
          );
          await _savePreferencesSyncedVersion(saved.version);
        } else {
          await _savePreferencesSyncedVersion(0);
        }
        return false;
      }

      await _storage.applyCloudPreferences(snapshot);
      await _savePreferencesSyncedVersion(snapshot.version);
      return true;
    } on CloudSyncException {
      if (throwOnError) rethrow;
      return false;
    } catch (_) {
      if (throwOnError) rethrow;
      return false;
    }
  }

  Future<void> pushCloudPreferences() => _runPreferencesOperation(() async {
    final config = cloudSyncConfig;
    if (!isCloudSyncMode || config == null) return;

    final local = _storage.readLocalCloudPreferences();
    try {
      final saved = await _cloudSyncClient.putPreferences(
        workerUrl: config.workerUrl,
        secret: config.secret,
        snapshot: local,
        expectedVersion: config.preferencesSyncedVersion,
      );
      await _savePreferencesSyncedVersion(saved.version);
    } on CloudSyncException catch (error) {
      if (!error.isVersionConflict) return;
      try {
        final latest = await _cloudSyncClient.fetchPreferences(
          workerUrl: config.workerUrl,
          secret: config.secret,
        );
        final latestVersion = latest.snapshot?.version ?? 0;
        final currentLocal = _storage.readLocalCloudPreferences();
        final saved = await _cloudSyncClient.putPreferences(
          workerUrl: config.workerUrl,
          secret: config.secret,
          snapshot: currentLocal,
          expectedVersion: latestVersion,
        );
        await _savePreferencesSyncedVersion(saved.version);
      } catch (_) {
        // The local preference write already succeeded; retry on a later push.
      }
    } catch (_) {
      // The local preference write already succeeded; retry on a later push.
    }
  });

  Future<void> _savePreferencesSyncedVersion(int version) async {
    final latest = _storage.getCloudSyncConfig();
    if (latest == null) return;
    await _storage.saveCloudSyncConfig(
      latest.copyWith(preferencesSyncedVersion: version),
    );
  }

  Future<UserSession?> _syncCloudSession({
    bool force = false,
    bool throwOnError = false,
  }) async {
    final config = cloudSyncConfig;
    if (config == null) return _currentSession;

    try {
      final result = await _cloudSyncClient.fetchSession(
        workerUrl: config.workerUrl,
        secret: config.secret,
        ifNoneMatchVersion: force ? null : config.syncedVersion,
      );
      if (result.isNotModified) {
        await _storage.saveCloudSyncConfig(
          config.copyWith(lastSyncedAt: DateTime.now().toUtc()),
        );
        return _currentSession;
      }
      final snapshot = result.snapshot;
      if (snapshot == null) {
        await _clearCloudSession();
        return null;
      }
      return await _applyCloudSnapshot(
        snapshot,
        _configForSnapshot(config, snapshot),
      );
    } on CloudSyncException catch (error) {
      if (throwOnError) rethrow;
      if (error.isAuthOrNotFound && _currentSession?.isExpired == true) {
        return null;
      }
      return _currentSession;
    } catch (_) {
      if (throwOnError) rethrow;
      return _currentSession;
    }
  }

  Future<UserSession?> _refreshCloudSessionIfNeeded() async {
    final synced = await _syncCloudSession();
    final config = cloudSyncConfig;
    if (synced == null || !synced.shouldRefresh || config == null) {
      return synced;
    }

    try {
      final result = await _cloudSyncClient.refreshSession(
        workerUrl: config.workerUrl,
        secret: config.secret,
      );
      return await _applyCloudSnapshot(
        result.session,
        _configForSnapshot(config, result.session),
      );
    } catch (error) {
      await _storage.saveCloudSyncConfig(
        config.copyWith(
          lastRefreshStatus: CloudRefreshStatus.failed,
          lastRefreshErrorCode: error is CloudSyncException ? error.code : null,
        ),
      );
      return synced.isExpired ? null : _currentSession;
    }
  }

  CloudSyncConfig _validatedConfig(String workerUrl, String secret) {
    final error =
        CloudSyncConfig.validateWorkerUrl(workerUrl) ??
        CloudSyncConfig.validateSecret(secret);
    if (error != null) throw CloudSyncException(code: 400, message: error);
    return CloudSyncConfig(workerUrl: workerUrl, secret: secret);
  }

  CloudSyncConfig _configForSnapshot(
    CloudSyncConfig config,
    CloudSessionSnapshot snapshot,
  ) => config.copyWith(
    syncedVersion: snapshot.version,
    lastSyncedAt: DateTime.now().toUtc(),
    lastRefreshedAt: DateTime.fromMillisecondsSinceEpoch(
      snapshot.lastRefreshedAt * 1000,
      isUtc: true,
    ),
    lastRefreshStatus: snapshot.lastRefreshStatus,
    lastRefreshErrorCode: snapshot.lastRefreshErrorCode,
  );

  Future<UserSession> _applyCloudSnapshot(
    CloudSessionSnapshot snapshot,
    CloudSyncConfig config, {
    String? previousUserId,
  }) async {
    await _storage.applyCloudSession(
      snapshot,
      config,
      previousUserId: previousUserId,
    );
    _apiClient.reloadCookiesFromStorage();
    return _currentSession = snapshot.token.toDomain(
      v1AccessToken: snapshot.v1Token?.accessToken,
      mobile: snapshot.mobile,
      nickname: snapshot.nickname,
    );
  }

  Future<void> _clearLocalSession() async {
    _currentSession = null;
    try {
      await _storage.clearSession();
    } finally {
      _apiClient.reloadCookiesFromStorage();
    }
  }

  Future<void> _clearCloudSession() async {
    await _storage.clearCloudSyncState();
    _apiClient.reloadCookiesFromStorage();
    _currentSession = null;
  }

  /// §2.6 Logout and clear persisted session.
  Future<void> logout({CloudLogoutScope scope = CloudLogoutScope.localOnly}) =>
      _runSessionOperation(() async {
        final config = cloudSyncConfig;
        if (config == null) {
          await _apiClient.logout();
          await _clearLocalSession();
          return;
        }
        if (scope == CloudLogoutScope.clearCloudAndLogout) {
          try {
            await _apiClient.logout();
          } catch (_) {
            // The Worker session can still be deleted if Zhuzher is offline.
          }
          await _cloudSyncClient.deleteSession(
            workerUrl: config.workerUrl,
            secret: config.secret,
          );
        }
        await _clearCloudSession();
      });
}
