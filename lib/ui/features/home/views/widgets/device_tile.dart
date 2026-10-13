import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../domain/models/access_device.dart';
import '../../../../../domain/models/open_result.dart';

class DeviceTile extends StatelessWidget {
  final AccessDevice device;
  final bool isOpening;
  final OpenDoorResult? recentResult;
  final VoidCallback? onToggleFavorite;
  final bool showFavoriteButton;

  const DeviceTile({
    super.key,
    required this.device,
    required this.isOpening,
    this.onToggleFavorite,
    this.recentResult,
    this.showFavoriteButton = true,
  });

  @override
  Widget build(BuildContext context) {
    final theme = M3ETheme.of(context);
    final scheme = theme.colorScheme;
    final isSuccess = recentResult?.isSuccess == true;
    final isBleNearby = device.isBleNearby;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        showFavoriteButton ? 8 : 16,
        12,
        16,
        12,
      ),
      child: Row(
        children: [
          if (showFavoriteButton) ...[
            M3EIconButton(
              variant: M3EIconButtonVariant.standard,
              size: M3EIconButtonSize.sm,
              isSelected: device.isFavorite,
              haptic: M3EHapticFeedback.light,
              icon: Icon(
                M3EIcons.star_outline_rounded,
                size: 20,
                color: scheme.onSurfaceVariant,
              ),
              selectedIcon: Icon(
                M3EIcons.star_rounded,
                size: 20,
                color: scheme.primary,
              ),
              onPressed: onToggleFavorite,
            ),
            const SizedBox(width: 6),
          ],
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  device.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.typography.emphasized.bodyLarge.copyWith(
                    color: scheme.onSurface,
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!device.isOnline)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: Icon(
                          M3EIcons.cloud_off_rounded,
                          size: 16,
                          color: scheme.error,
                        ),
                      )
                    else if (device.supportsRemote)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: Icon(
                          M3EIcons.wifi_rounded,
                          size: 16,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    if (device.supportsBluetooth)
                      Icon(
                        isBleNearby
                            ? M3EIcons.bluetooth_connected_rounded
                            : M3EIcons.bluetooth_rounded,
                        size: 16,
                        color: isBleNearby
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                      ),
                  ],
                ),
              ],
            ),
          ),
          if (isOpening) ...[
            const SizedBox(width: 12),
            const M3ELoadingIndicator(size: 24),
          ] else if (isSuccess) ...[
            const SizedBox(width: 12),
            Icon(
              M3EIcons.check_rounded,
              size: 20,
              color: scheme.primary,
            ),
          ],
        ],
      ),
    );
  }
}
