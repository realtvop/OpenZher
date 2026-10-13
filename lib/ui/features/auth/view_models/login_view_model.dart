import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../../data/models/api_models.dart';
import '../../../../data/repositories/auth_repository.dart';
import '../../../../domain/models/user_session.dart';

class LoginViewModel extends ChangeNotifier {
  final AuthRepository authRepository;

  bool _isSendingSms = false;
  bool _isLoggingIn = false;
  int _countdownSeconds = 0;
  String? _errorMessage;
  String? _statusMessage;
  Timer? _countdownTimer;

  LoginViewModel({required this.authRepository});

  bool get isSendingSms => _isSendingSms;
  bool get isLoggingIn => _isLoggingIn;
  int get countdownSeconds => _countdownSeconds;
  bool get canSendSms => !_isSendingSms && _countdownSeconds == 0;
  String? get errorMessage => _errorMessage;
  String? get statusMessage => _statusMessage;

  void clearMessages() {
    if (_errorMessage != null || _statusMessage != null) {
      _errorMessage = null;
      _statusMessage = null;
      notifyListeners();
    }
  }

  Future<bool> sendSmsCode(String rawPhone) async {
    final phone = rawPhone.trim();
    if (!_isValidPhone(phone)) {
      _errorMessage = '请输入有效的 11 位手机号码';
      _statusMessage = null;
      notifyListeners();
      return false;
    }

    _isSendingSms = true;
    _errorMessage = null;
    _statusMessage = null;
    notifyListeners();

    try {
      await authRepository.sendSmsCode(phone);
      _statusMessage = '验证码已发送，请留意短信';
      _startCountdown(60);
      return true;
    } on ApiException catch (e) {
      if (e.isGraphicCaptchaRequired) {
        _errorMessage = '触发图形验证码风控 (700)，请稍后重试';
      } else {
        _errorMessage = e.message;
      }
      return false;
    } catch (e) {
      _errorMessage = '发送验证码失败：$e';
      return false;
    } finally {
      _isSendingSms = false;
      notifyListeners();
    }
  }

  Future<UserSession?> login({
    required String rawPhone,
    required String rawSmsCode,
  }) async {
    final phone = rawPhone.trim();
    final smsCode = rawSmsCode.trim();

    if (!_isValidPhone(phone)) {
      _errorMessage = '请输入有效的 11 位手机号码';
      notifyListeners();
      return null;
    }
    if (smsCode.length < 4) {
      _errorMessage = '请输入短信验证码';
      notifyListeners();
      return null;
    }

    _isLoggingIn = true;
    _errorMessage = null;
    _statusMessage = null;
    notifyListeners();

    try {
      final session = await authRepository.login(
        phone: phone,
        smsCode: smsCode,
      );
      return session;
    } on ApiException catch (e) {
      _errorMessage = e.message;
      return null;
    } catch (e) {
      _errorMessage = '登录失败：$e';
      return null;
    } finally {
      _isLoggingIn = false;
      notifyListeners();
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
    _countdownTimer?.cancel();
    super.dispose();
  }
}
