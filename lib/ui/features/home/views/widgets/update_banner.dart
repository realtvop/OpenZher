import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../domain/models/app_update.dart';

/// Compact non-intrusive banner shown at the top of Home when a newer GitHub
/// release is available.
class UpdateBanner extends StatelessWidget {
  final AppReleaseInfo release;
  final VoidCallback onUpdate;
  final VoidCallback onIgnore;

  const UpdateBanner({
    super.key,
    required this.release,
    required this.onUpdate,
    required this.onIgnore,
  });

  @override
  Widget build(BuildContext context) {
    final theme = M3ETheme.of(context);
    final scheme = theme.colorScheme;
    final emphasized = theme.typography.emphasized;

    return M3ECard(
      key: const ValueKey('home-update-banner'),
      variant: M3ECardVariant.filled,
      color: scheme.secondaryContainer,
      padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
      child: Row(
        children: [
          M3EShapeContainer.cookie6Sided(
            width: 36,
            height: 36,
            color: scheme.primaryContainer,
            child: Center(
              child: Icon(
                Icons.system_update_rounded,
                size: 18,
                color: scheme.onPrimaryContainer,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              '发现新版本 ${release.displayVersion}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: emphasized.titleSmall.copyWith(
                color: scheme.onSecondaryContainer,
              ),
            ),
          ),
          const SizedBox(width: 8),
          M3EButton.tonal(
            size: M3EButtonSize.sm,
            shape: M3EButtonShape.round,
            onPressed: onUpdate,
            child: const Text('更新'),
          ),
          M3EIconButton(
            variant: M3EIconButtonVariant.standard,
            size: M3EIconButtonSize.sm,
            tooltip: '忽略此版本',
            semanticLabel: '忽略此版本',
            onPressed: onIgnore,
            icon: Icon(
              Icons.close_rounded,
              size: 18,
              color: scheme.onSecondaryContainer,
            ),
          ),
        ],
      ),
    );
  }
}
