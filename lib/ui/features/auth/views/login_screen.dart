import 'package:flutter/services.dart';
import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../domain/models/cloud_sync.dart';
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
  late final TextEditingController _workerUrlController;
  late final TextEditingController _secretController;
  final FocusNode _codeFocusNode = FocusNode();
  String _lastWorkerUrlText = '';
  String _lastSecretText = '';

  @override
  void initState() {
    super.initState();
    _phoneController = TextEditingController(text: widget.initialPhone);
    _codeController = TextEditingController();
    _workerUrlController = TextEditingController();
    _secretController = TextEditingController();
  }

  @override
  void dispose() {
    _phoneController.dispose();
    _codeController.dispose();
    _workerUrlController.dispose();
    _secretController.dispose();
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

  Future<void> _handleImportPairing() async {
    M3EHaptics.trigger(M3EHapticFeedback.light);
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    final parsed = widget.viewModel.parsePairingInput(data?.text ?? '');
    if (parsed == null) {
      M3ESnackbar.show(
        context,
        message: '剪贴板中没有有效的配对配置',
        duration: const Duration(seconds: 2),
      );
      return;
    }
    _lastWorkerUrlText = parsed.workerUrl;
    _lastSecretText = parsed.secret;
    _workerUrlController.text = parsed.workerUrl;
    _secretController.text = parsed.secret;
    widget.viewModel.resetCloudConnection();
    M3ESnackbar.show(
      context,
      message: '已导入配对配置',
      duration: const Duration(seconds: 2),
    );
  }

  Future<void> _handleConnectCloud() async {
    M3EHaptics.trigger(M3EHapticFeedback.medium);
    FocusScope.of(context).unfocus();
    final session = await widget.viewModel.connectCloudSync(
      rawWorkerUrl: _workerUrlController.text,
      rawSecret: _secretController.text,
    );
    if (session != null && mounted) {
      widget.onLoginSuccess(session);
    }
  }

  Future<void> _handleInitializeCloud() async {
    M3EHaptics.trigger(M3EHapticFeedback.medium);
    FocusScope.of(context).unfocus();
    final session = await widget.viewModel.loginAndInitializeCloudSync(
      rawWorkerUrl: _workerUrlController.text,
      rawSecret: _secretController.text,
      rawPhone: _phoneController.text,
      rawSmsCode: _codeController.text,
    );
    if (session != null && mounted) {
      widget.onLoginSuccess(session);
    }
  }

  List<Widget> _buildSmsFields({
    required LoginViewModel vm,
    required double codeFieldTopInset,
    required double codeFieldHeight,
    required VoidCallback onSubmitted,
  }) {
    return [
      M3ETextField(
        key: const ValueKey('login-phone-field'),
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
              key: const ValueKey('login-code-field'),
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
              onSubmitted: (_) => onSubmitted(),
            ),
          ),
          const SizedBox(width: 12),
          Padding(
            padding: EdgeInsets.only(top: codeFieldTopInset),
            child: SizedBox(
              height: codeFieldHeight,
              child: M3EButton.tonal(
                size: M3EButtonSize.md,
                shape: M3EButtonShape.square,
                enabled: vm.canSendSms,
                onPressed: vm.canSendSms ? _handleSendSms : null,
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
    ];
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
            final isCloudBusy = vm.isConnectingCloud || vm.isLoggingIn;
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
                            M3ESegmentedButton<AuthMode>(
                              semanticLabel: '登录模式',
                              segments: const [
                                M3ESegment(
                                  value: AuthMode.local,
                                  label: '本地登录',
                                  icon: Icon(M3EIcons.phone_iphone_rounded),
                                ),
                                M3ESegment(
                                  value: AuthMode.cloudSync,
                                  label: '云同步',
                                  icon: Icon(M3EIcons.cloud_sync_rounded),
                                ),
                              ],
                              selected: {vm.authMode},
                              onSelectionChanged: (selected) {
                                if (selected.isNotEmpty) {
                                  vm.setAuthMode(selected.first);
                                }
                              },
                            ),
                            const SizedBox(height: 20),
                            if (vm.authMode == AuthMode.local) ...[
                              ..._buildSmsFields(
                                vm: vm,
                                codeFieldTopInset: codeFieldTopInset,
                                codeFieldHeight: codeFieldHeight,
                                onSubmitted: _handleLogin,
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
                            ] else ...[
                              M3ETextField(
                                key: const ValueKey('login-worker-url-field'),
                                controller: _workerUrlController,
                                label: 'Worker 地址',
                                placeholder: 'https://sync.example.com',
                                variant: M3ETextFieldVariant.outlined,
                                keyboardType: TextInputType.url,
                                textInputAction: TextInputAction.next,
                                showClearButton: true,
                                leading: const Icon(M3EIcons.link_rounded),
                                errorText: vm.workerUrlErrorMessage,
                                enabled: !isCloudBusy,
                                onChanged: (value) {
                                  if (value == _lastWorkerUrlText) return;
                                  _lastWorkerUrlText = value;
                                  vm.resetCloudConnection();
                                },
                              ),
                              const SizedBox(height: 16),
                              M3ETextField(
                                key: const ValueKey('login-secret-field'),
                                controller: _secretController,
                                label: '访问密钥',
                                variant: M3ETextFieldVariant.outlined,
                                obscureText: true,
                                showPasswordToggle: true,
                                showPasswordSemanticsLabel: '显示密钥',
                                hidePasswordSemanticsLabel: '隐藏密钥',
                                leading: const Icon(M3EIcons.key_rounded),
                                errorText: vm.secretErrorMessage,
                                enabled: !isCloudBusy,
                                onChanged: (value) {
                                  if (value == _lastSecretText) return;
                                  _lastSecretText = value;
                                  vm.resetCloudConnection();
                                },
                              ),
                              const SizedBox(height: 8),
                              Align(
                                alignment: Alignment.centerLeft,
                                child: M3EButton.text(
                                  enabled: !isCloudBusy,
                                  onPressed: isCloudBusy
                                      ? null
                                      : _handleImportPairing,
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        M3EIcons.content_paste_rounded,
                                        size: 18,
                                      ),
                                      SizedBox(width: 8),
                                      Text('从剪贴板导入配对配置'),
                                    ],
                                  ),
                                ),
                              ),
                              if (vm.cloudErrorMessage != null) ...[
                                const SizedBox(height: 8),
                                Text(
                                  vm.cloudErrorMessage!,
                                  style: theme.typography.baseline.bodyMedium
                                      .copyWith(color: scheme.error),
                                ),
                              ],
                              if (!vm.isCloudConnectedEmpty) ...[
                                const SizedBox(height: 20),
                                M3EButton.filled(
                                  size: M3EButtonSize.md,
                                  shape: M3EButtonShape.round,
                                  enabled: !vm.isConnectingCloud,
                                  onPressed: vm.isConnectingCloud
                                      ? null
                                      : _handleConnectCloud,
                                  child: vm.isConnectingCloud
                                      ? M3ELoadingIndicator(
                                          size: 28,
                                          color: scheme.onPrimary,
                                        )
                                      : const Text('连接 Worker'),
                                ),
                              ] else ...[
                                const SizedBox(height: 12),
                                DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: scheme.secondaryContainer,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.all(12),
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Icon(
                                          M3EIcons.cloud_done_rounded,
                                          size: 20,
                                          color: scheme.onSecondaryContainer,
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Text(
                                            '已连接 Worker，当前云端暂无凭据，请完成短信验证以初始化',
                                            style: theme
                                                .typography
                                                .baseline
                                                .bodyMedium
                                                .copyWith(
                                                  color: scheme
                                                      .onSecondaryContainer,
                                                ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 16),
                                ..._buildSmsFields(
                                  vm: vm,
                                  codeFieldTopInset: codeFieldTopInset,
                                  codeFieldHeight: codeFieldHeight,
                                  onSubmitted: _handleInitializeCloud,
                                ),
                                const SizedBox(height: 24),
                                M3EButton.filled(
                                  size: M3EButtonSize.md,
                                  shape: M3EButtonShape.round,
                                  enabled: !vm.isLoggingIn,
                                  onPressed: vm.isLoggingIn
                                      ? null
                                      : _handleInitializeCloud,
                                  child: vm.isLoggingIn
                                      ? M3ELoadingIndicator(
                                          size: 28,
                                          color: scheme.onPrimary,
                                        )
                                      : const Text('登录并上传凭据'),
                                ),
                              ],
                            ],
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
