import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../domain/models/user_session.dart';

class SettingsScreen extends StatefulWidget {
  final UserSession session;
  final Future<void> Function() onLogout;
  final VoidCallback onLoggedOut;

  const SettingsScreen({
    super.key,
    required this.session,
    required this.onLogout,
    required this.onLoggedOut,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _isLoggingOut = false;

  String get _nickname {
    final nickname = widget.session.nickname?.trim();
    return nickname == null || nickname.isEmpty ? '未设置' : nickname;
  }

  String get _mobile {
    final mobile = widget.session.mobile?.trim();
    return mobile == null || mobile.isEmpty ? '未记录' : mobile;
  }

  Future<void> _confirmLogout() async {
    final confirmed = await M3EDialog.show<bool>(
      context,
      dialog: M3EDialog(
        title: '退出登录',
        actions: [
          M3EButton.text(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          M3EButton.tonal(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('退出'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _isLoggingOut = true);
    try {
      await widget.onLogout();
      if (!mounted) return;
      Navigator.of(context).pop();
      widget.onLoggedOut();
    } catch (error) {
      if (!mounted) return;
      setState(() => _isLoggingOut = false);
      M3ESnackbar.show(
        context,
        message: '退出登录失败：$error',
        duration: const Duration(seconds: 2),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = M3ETheme.of(context);
    final scheme = theme.colorScheme;
    final emphasized = theme.typography.emphasized;

    return Scaffold(
      backgroundColor: scheme.surface,
      appBar: M3EAppBar.top(
        backgroundColor: scheme.surface,
        leading: M3EIconButton(
          variant: M3EIconButtonVariant.standard,
          tooltip: '返回',
          semanticLabel: '返回',
          onPressed: () => Navigator.of(context).maybePop(),
          icon: const Icon(M3EIcons.arrow_back_rounded),
        ),
        title: Text(
          '设置',
          style: emphasized.titleLarge.copyWith(color: scheme.onSurface),
        ),
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
          children: [
            Text(
              '账号信息',
              style: emphasized.titleMedium.copyWith(color: scheme.onSurface),
            ),
            const SizedBox(height: 12),
            M3EList(
              color: scheme.surfaceContainerLow,
              outerRadius: 20,
              innerRadius: 4,
              gap: 2,
              itemCount: 3,
              itemBuilder: (context, index) {
                return switch (index) {
                  0 => M3EListItem(
                    headline: '昵称',
                    supportingText: _nickname,
                    leading: _AccountIcon(
                      icon: M3EIcons.person_rounded,
                      color: scheme.primaryContainer,
                      foregroundColor: scheme.onPrimaryContainer,
                    ),
                  ),
                  1 => M3EListItem(
                    headline: '手机号',
                    supportingText: _mobile,
                    leading: _AccountIcon(
                      icon: M3EIcons.phone_iphone_rounded,
                      color: scheme.secondaryContainer,
                      foregroundColor: scheme.onSecondaryContainer,
                    ),
                  ),
                  _ => M3EListItem(
                    headline: '用户 ID',
                    supportingText: widget.session.userId,
                    leading: _AccountIcon(
                      icon: M3EIcons.badge_rounded,
                      color: scheme.tertiaryContainer,
                      foregroundColor: scheme.onTertiaryContainer,
                    ),
                  ),
                };
              },
            ),
            const SizedBox(height: 24),
            M3EButton.tonal(
              size: M3EButtonSize.md,
              shape: M3EButtonShape.round,
              enabled: !_isLoggingOut,
              onPressed: _isLoggingOut ? null : _confirmLogout,
              child: _isLoggingOut
                  ? const M3ELoadingIndicator(size: 28)
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(M3EIcons.logout_rounded, color: scheme.error),
                        const SizedBox(width: 8),
                        Text('退出登录', style: TextStyle(color: scheme.error)),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AccountIcon extends StatelessWidget {
  final IconData icon;
  final Color color;
  final Color foregroundColor;

  const _AccountIcon({
    required this.icon,
    required this.color,
    required this.foregroundColor,
  });

  @override
  Widget build(BuildContext context) {
    return M3EShapeContainer.cookie6Sided(
      width: 40,
      height: 40,
      color: color,
      child: Center(child: Icon(icon, size: 20, color: foregroundColor)),
    );
  }
}
