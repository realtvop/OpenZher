import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../../data/models/api_models.dart';
import '../../../../data/repositories/auth_repository.dart';
import '../../../../domain/models/cloud_sync.dart';
import '../../../../domain/models/user_session.dart';

class LoginViewModel extends ChangeNotifier {
  final AuthRepository authRepository;

  bool _isSendingSms = false;
  bool _isLoggingIn = false;
  int _countdownSeconds = 0;
  String? _phoneErrorMessage;
  String? _codeErrorMessage;
  String? _statusMessage;
  Timer? _countdownTimer;
  AuthMode _authMode = AuthMode.local;
  bool _isConnectingCloud = false;
  bool _isCloudConnectedEmpty = false;
  String? _workerUrlErrorMessage;
  String? _secretErrorMessage;
  String? _cloudErrorMessage;
  bool _isDisposed = false;

  LoginViewModel({required this.authRepository});

  bool get isSendingSms => _isSendingSms;
  bool get isLoggingIn => _isLoggingIn;
  int get countdownSeconds => _countdownSeconds;
  bool get canSendSms => !_isSendingSms && _countdownSeconds == 0;
  String? get phoneErrorMessage => _phoneErrorMessage;
  String? get codeErrorMessage => _codeErrorMessage;
  String? get errorMessage => _phoneErrorMessage ?? _codeErrorMessage;
  String? get statusMessage => _statusMessage;
  AuthMode get authMode => _authMode;
  bool get isConnectingCloud => _isConnectingCloud;
  bool get isCloudConnectedEmpty => _isCloudConnectedEmpty;
  String? get workerUrlErrorMessage => _workerUrlErrorMessage;
  String? get secretErrorMessage => _secretErrorMessage;
  String? get cloudErrorMessage => _cloudErrorMessage;

  void setAuthMode(AuthMode mode) {
    if (_authMode == mode || _isConnectingCloud || _isLoggingIn) return;
    _authMode = mode;
    resetCloudConnection();
  }

  ({String workerUrl, String secret})? parsePairingInput(String raw) =>
      CloudSyncConfig.tryParsePairingInput(raw);

  void resetCloudConnection() {
    _isCloudConnectedEmpty = false;
    _workerUrlErrorMessage = null;
    _secretErrorMessage = null;
    _cloudErrorMessage = null;
    notifyListeners();
  }

  bool _validateCloudConnection(String workerUrl, String secret) {
    _workerUrlErrorMessage = CloudSyncConfig.validateWorkerUrl(workerUrl);
    _secretErrorMessage = CloudSyncConfig.validateSecret(secret);
    _cloudErrorMessage = null;
    final valid = _workerUrlErrorMessage == null && _secretErrorMessage == null;
    if (!valid) notifyListeners();
    return valid;
  }

  Future<UserSession?> connectCloudSync({
    required String rawWorkerUrl,
    required String rawSecret,
  }) async {
    if (_isConnectingCloud || _isLoggingIn) return null;
    _isCloudConnectedEmpty = false;
    if (!_validateCloudConnection(rawWorkerUrl, rawSecret)) return null;

    _isConnectingCloud = true;
    notifyListeners();
    try {
      final result = await authRepository.connectCloudSync(
        workerUrl: rawWorkerUrl,
        secret: rawSecret,
      );
      _isCloudConnectedEmpty =
          result.outcome == CloudConnectOutcome.connectedEmpty;
      return result.session;
    } on CloudSyncException catch (error) {
      _cloudErrorMessage = error.message;
      return null;
    } catch (_) {
      _cloudErrorMessage = '连接 Worker 失败';
      return null;
    } finally {
      _isConnectingCloud = false;
      if (!_isDisposed) notifyListeners();
    }
  }

  Future<UserSession?> loginAndInitializeCloudSync({
    required String rawWorkerUrl,
    required String rawSecret,
    required String rawPhone,
    required String rawSmsCode,
  }) async {
    if (_isConnectingCloud || _isLoggingIn) return null;
    if (!_validateCloudConnection(rawWorkerUrl, rawSecret)) return null;
    return _submitLogin(
      rawPhone: rawPhone,
      rawSmsCode: rawSmsCode,
      action: (phone, smsCode) async {
        final session = await authRepository.initializeCloudSyncWithLogin(
          workerUrl: rawWorkerUrl,
          secret: rawSecret,
          phone: phone,
          smsCode: smsCode,
        );
        _isCloudConnectedEmpty = false;
        return session;
      },
    );
  }

  void clearMessages() {
    if (_phoneErrorMessage != null ||
        _codeErrorMessage != null ||
        _statusMessage != null) {
      _phoneErrorMessage = null;
      _codeErrorMessage = null;
      _statusMessage = null;
      notifyListeners();
    }
  }

  Future<bool> sendSmsCode(String rawPhone) async {
    final phone = rawPhone.trim();
    if (!_isValidPhone(phone)) {
      _phoneErrorMessage = '请输入有效的 11 位手机号码';
      _codeErrorMessage = null;
      _statusMessage = null;
      notifyListeners();
      return false;
    }

    _isSendingSms = true;
    _phoneErrorMessage = null;
    _codeErrorMessage = null;
    _statusMessage = null;
    notifyListeners();

    try {
      await authRepository.sendSmsCode(phone);
      _statusMessage = '验证码已发送，请留意短信';
      _startCountdown(60);
      return true;
    } on ApiException catch (e) {
      if (e.isGraphicCaptchaRequired) {
        _codeErrorMessage = '触发图形验证码风控 (700)，请稍后重试';
      } else {
        _codeErrorMessage = e.message;
      }
      return false;
    } catch (e) {
      _codeErrorMessage = '发送验证码失败：$e';
      return false;
    } finally {
      _isSendingSms = false;
      notifyListeners();
    }
  }

  Future<UserSession?> login({
    required String rawPhone,
    required String rawSmsCode,
  }) => _submitLogin(
    rawPhone: rawPhone,
    rawSmsCode: rawSmsCode,
    action: (phone, code) => authRepository.login(phone: phone, smsCode: code),
  );

  Future<UserSession?> _submitLogin({
    required String rawPhone,
    required String rawSmsCode,
    required Future<UserSession> Function(String phone, String code) action,
  }) async {
    final phone = rawPhone.trim();
    final smsCode = rawSmsCode.trim();

    if (!_isValidPhone(phone)) {
      _phoneErrorMessage = '请输入有效的 11 位手机号码';
      _codeErrorMessage = null;
      notifyListeners();
      return null;
    }
    if (smsCode.length < 4) {
      _phoneErrorMessage = null;
      _codeErrorMessage = '请输入短信验证码';
      notifyListeners();
      return null;
    }

    _isLoggingIn = true;
    _phoneErrorMessage = null;
    _codeErrorMessage = null;
    _statusMessage = null;
    notifyListeners();

    try {
      return await action(phone, smsCode);
    } on CloudSyncException catch (e) {
      _cloudErrorMessage = e.message;
      return null;
    } on ApiException catch (e) {
      _codeErrorMessage = e.message;
      return null;
    } catch (e) {
      _codeErrorMessage = '登录失败：$e';
      return null;
    } finally {
      _isLoggingIn = false;
      if (!_isDisposed) notifyListeners();
    }
  }

  bool _isValidPhone(String phone) {
    return RegExp(r'^1\d{10}$').hasMatch(phone);
  }

  void _startCountdown(int seconds) {
    _countdownTimer?.cancel();
    _countdownSeconds = seconds;
    notifyListeners();

    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_countdownSeconds <= 1) {
        timer.cancel();
        _countdownSeconds = 0;
      } else {
        _countdownSeconds -= 1;
      }
      notifyListeners();
    });
  }

  @override
  void dispose() {
    _isDisposed = true;
    _countdownTimer?.cancel();
    super.dispose();
  }
}
