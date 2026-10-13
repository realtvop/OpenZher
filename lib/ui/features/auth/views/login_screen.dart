import 'package:flutter/services.dart';
import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../domain/models/user_session.dart';
import '../view_models/login_view_model.dart';

class LoginScreen extends StatefulWidget {
  final LoginViewModel viewModel;
  final String initialPhone;
  final ValueChanged<UserSession> onLoginSuccess;

  const LoginScreen({
    super.key,
    required this.viewModel,
    required this.onLoginSuccess,
    this.initialPhone = '',
  });

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  late final TextEditingController _phoneController;
  late final TextEditingController _codeController;
  final FocusNode _codeFocusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _phoneController = TextEditingController(text: widget.initialPhone);
    _codeController = TextEditingController();
  }

  @override
  void dispose() {
    _phoneController.dispose();
    _codeController.dispose();
    _codeFocusNode.dispose();
    super.dispose();
  }

  Future<void> _handleSendSms() async {
    M3EHaptics.trigger(M3EHapticFeedback.light);
    final sent = await widget.viewModel.sendSmsCode(_phoneController.text);
    if (sent && mounted) {
      _codeFocusNode.requestFocus();
    }
  }

  Future<void> _handleLogin() async {
    M3EHaptics.trigger(M3EHapticFeedback.medium);
    FocusScope.of(context).unfocus();
    final session = await widget.viewModel.login(
      rawPhone: _phoneController.text,
      rawSmsCode: _codeController.text,
    );
    if (session != null && mounted) {
      widget.onLoginSuccess(session);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = M3ETheme.of(context);
    final scheme = theme.colorScheme;
    final emphasized = theme.typography.emphasized;
    final fieldTheme = theme.textFieldTheme;
    final codeFieldTopInset =
        M3ETextFieldTheme.lineHeightOf(
          fieldTheme.resolveFloatingLabelStyle(theme.typeScale),
        ) /
        2;
    final codeFieldHeight = fieldTheme.heightFor(fieldTheme.density);

    return Scaffold(
      backgroundColor: scheme.surface,
      body: SafeArea(
        child: ListenableBuilder(
          listenable: widget.viewModel,
          builder: (context, _) {
            final vm = widget.viewModel;
            return Align(
              alignment: Alignment.topCenter,
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 400),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Align(
                        alignment: Alignment.centerLeft,
                        child: M3EShapeContainer.cookie9Sided(
                          width: 68,
                          height: 68,
                          color: scheme.primaryContainer,
                          child: Center(
                            child: Icon(
                              M3EIcons.sensor_door_rounded,
                              size: 32,
                              color: scheme.onPrimaryContainer,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),
                      Text(
                        '开这儿',
                        style: emphasized.headlineLarge.copyWith(
                          color: scheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: 28),
                      M3ECard(
                        variant: M3ECardVariant.filled,
                        color: scheme.surfaceContainerLow,
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            M3ETextField(
                              controller: _phoneController,
                              label: '手机号',
                              variant: M3ETextFieldVariant.outlined,
                              keyboardType: TextInputType.phone,
                              textInputAction: TextInputAction.next,
                              showClearButton: true,
                              errorText: vm.phoneErrorMessage,
                              leading: const Icon(M3EIcons.phone_iphone_rounded),
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                                LengthLimitingTextInputFormatter(11),
                              ],
                              onChanged: (_) => vm.clearMessages(),
                            ),
                            const SizedBox(height: 16),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: M3ETextField(
                                    controller: _codeController,
                                    focusNode: _codeFocusNode,
                                    label: '验证码',
                                    variant: M3ETextFieldVariant.outlined,
                                    keyboardType: TextInputType.number,
                                    textInputAction: TextInputAction.done,
                                    errorText: vm.codeErrorMessage,
                                    leading: const Icon(M3EIcons.pin_rounded),
                                    inputFormatters: [
                                      FilteringTextInputFormatter.digitsOnly,
                                      LengthLimitingTextInputFormatter(6),
                                    ],
                                    onChanged: (_) => vm.clearMessages(),
                                    onSubmitted: (_) => _handleLogin(),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Padding(
                                  padding: EdgeInsets.only(
                                    top: codeFieldTopInset,
                                  ),
                                  child: SizedBox(
                                    height: codeFieldHeight,
                                    child: M3EButton.tonal(
                                      size: M3EButtonSize.md,
                                      shape: M3EButtonShape.square,
                                      enabled: vm.canSendSms,
                                      onPressed: vm.canSendSms
                                          ? _handleSendSms
                                          : null,
                                      child: vm.isSendingSms
                                          ? const M3ELoadingIndicator(size: 28)
                                          : Text(
                                              vm.countdownSeconds > 0
                                                  ? '${vm.countdownSeconds}s'
                                                  : '获取验证码',
                                            ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 24),
                            M3EButton.filled(
                              size: M3EButtonSize.md,
                              shape: M3EButtonShape.round,
                              enabled: !vm.isLoggingIn,
                              onPressed: vm.isLoggingIn ? null : _handleLogin,
                              child: vm.isLoggingIn
                                  ? M3ELoadingIndicator(
                                      size: 28,
                                      color: scheme.onPrimary,
                                    )
                                  : const Text('登录'),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
