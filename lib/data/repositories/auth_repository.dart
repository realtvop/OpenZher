import '../../domain/models/user_session.dart';
import '../services/api_client.dart';
import '../services/local_storage_service.dart';

class AuthRepository {
  final ZhuzherApiClient _apiClient;
  final LocalStorageService _storage;

  UserSession? _currentSession;

  AuthRepository({
    required ZhuzherApiClient apiClient,
    required LocalStorageService storage,
  }) : _apiClient = apiClient,
       _storage = storage;

  UserSession? get currentSession => _currentSession;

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
  Future<UserSession?> refreshSessionIfNeeded() async {
    final session = _currentSession;
    if (session == null || !session.shouldRefresh) return session;

    if (session.refreshToken.isNotEmpty) {
      try {
        final refreshed = await _apiClient.refreshAccessToken(
          session.refreshToken,
        );
        await _storage.saveTokenData(refreshed);
        final v1Token = _storage.getV1TokenData();
        final refreshedSession = refreshed.toDomain(
          v1AccessToken: v1Token?.accessToken,
          mobile: _storage.getUserMobile(),
          nickname: _storage.getUserNickname(),
        );
        _currentSession = refreshedSession;
        return refreshedSession;
      } catch (_) {
        if (session.isExpired) {
          await _storage.clearSession();
          _currentSession = null;
          return null;
        }
      }
    } else if (session.isExpired) {
      await _storage.clearSession();
      _currentSession = null;
      return null;
    }

    return session;
  }

  /// §2.2 Send SMS verification code.
  Future<void> sendSmsCode(String phone) async {
    await _apiClient.sendSmsCode(phone: phone);
  }

  /// §2.3 & §2.4 Login with phone + SMS code, save v3 token, fetch v1 token, and report device.
  Future<UserSession> login({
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

    final session = tokenDto.toDomain(
      v1AccessToken: v1Access,
      mobile: phone.trim(),
    );
    _currentSession = session;
    return session;
  }

  /// §2.6 Logout and clear persisted session.
  Future<void> logout() async {
    await _apiClient.logout();
    await _storage.clearSession();
    _currentSession = null;
  }
}
