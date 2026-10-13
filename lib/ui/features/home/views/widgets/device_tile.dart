import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../domain/models/access_device.dart';
import '../../../../../domain/models/open_result.dart';

class DeviceTile extends StatelessWidget {
  final AccessDevice device;
  final bool isOpening;
  final OpenDoorResult? recentResult;
  final VoidCallback? onToggleFavorite;
  final VoidCallback? onDeleteLocation;
  final VoidCallback? onToggleLocationDisabled;
  final bool showFavoriteButton;
  final bool showFavoriteIcon;
  final bool showLocationButton;
  final bool hasSavedLocation;
  final bool isLocationDisabled;
  final bool isLocationNearby;
  final bool enableSwipe;

  const DeviceTile({
    super.key,
    required this.device,
    required this.isOpening,
    this.onToggleFavorite,
    this.onDeleteLocation,
    this.onToggleLocationDisabled,
    this.recentResult,
    this.showFavoriteButton = true,
    this.showFavoriteIcon = true,
    this.showLocationButton = true,
    this.hasSavedLocation = false,
    this.isLocationDisabled = false,
    this.isLocationNearby = false,
    this.enableSwipe = true,
  });

  @override
  Widget build(BuildContext context) {
    final theme = M3ETheme.of(context);
    final scheme = theme.colorScheme;
    final isSuccess = recentResult?.isSuccess == true;
    final isBleNearby = device.isBleNearby;

    final tileContent = Padding(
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
                    if (device.isFavorite && !showFavoriteButton && showFavoriteIcon)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: Icon(
                          M3EIcons.star_rounded,
                          size: 16,
                          color: scheme.primary,
                        ),
                      ),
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
                      Padding(
                        padding: EdgeInsets.only(
                          right:
                              ((hasSavedLocation || isLocationDisabled) &&
                                  !showLocationButton)
                              ? 8
                              : 0,
                        ),
                        child: Icon(
                          isBleNearby
                              ? M3EIcons.bluetooth_connected_rounded
                              : M3EIcons.bluetooth_rounded,
                          size: 16,
                          color: isBleNearby
                              ? scheme.primary
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                    if ((hasSavedLocation || isLocationDisabled) &&
                        !showLocationButton)
                      Icon(
                        isLocationDisabled
                            ? M3EIcons.location_disabled_rounded
                            : M3EIcons.location_on_rounded,
                        size: 16,
                        color: !isLocationDisabled && isLocationNearby
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                      ),
                  ],
                ),
              ],
            ),
          ),
          if ((hasSavedLocation || isLocationDisabled) && showLocationButton)
            M3EIconButton(
              key: ValueKey('saved-location-${device.uniqueKey}'),
              variant: M3EIconButtonVariant.standard,
              size: M3EIconButtonSize.sm,
              tooltip: isLocationDisabled
                  ? '已禁用定位，点击重新启用'
                  : isLocationNearby
                  ? '已在门禁附近'
                  : '已保存定位，点击删除',
              haptic: M3EHapticFeedback.light,
              icon: Icon(
                isLocationDisabled
                    ? M3EIcons.location_disabled_rounded
                    : M3EIcons.location_on_rounded,
                size: 20,
                color: !isLocationDisabled && isLocationNearby
                    ? scheme.primary
                    : scheme.onSurfaceVariant,
              ),
              onPressed: isLocationDisabled
                  ? onToggleLocationDisabled
                  : onDeleteLocation,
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

    if (!enableSwipe) {
      return tileContent;
    }

    final hasDeleteAction = hasSavedLocation && onDeleteLocation != null;
    final hasLocationToggleAction = onToggleLocationDisabled != null;
    final hasEndAction = hasDeleteAction || hasLocationToggleAction;
    final hasStartAction = onToggleFavorite != null;

    if (!hasStartAction && !hasEndAction) {
      return tileContent;
    }

    final surfaceCard = Material(
      color: scheme.surfaceContainerLow,
      child: tileContent,
    );

    return Slidable(
      key: ValueKey('slidable-${device.uniqueKey}'),
      groupTag: 'doors',
      startActionPane: hasStartAction
          ? ActionPane(
              motion: const BehindMotion(),
              extentRatio: 0.25,
              children: [
                _M3ESlidableAction(
                  actionKey: ValueKey('swipe-favorite-${device.uniqueKey}'),
                  onPressed: onToggleFavorite,
                  backgroundColor: device.isFavorite
                      ? scheme.secondaryContainer
                      : scheme.primaryContainer,
                  foregroundColor: device.isFavorite
                      ? scheme.onSecondaryContainer
                      : scheme.onPrimaryContainer,
                  icon: device.isFavorite
                      ? M3EIcons.star_rounded
                      : M3EIcons.star_outline_rounded,
                  label: device.isFavorite ? '取消常用' : '设为常用',
                ),
              ],
            )
          : null,
      endActionPane: hasEndAction
          ? ActionPane(
              motion: const BehindMotion(),
              extentRatio:
                  (hasDeleteAction && hasLocationToggleAction) ? 0.48 : 0.25,
              children: [
                if (hasLocationToggleAction)
                  _M3ESlidableAction(
                    actionKey:
                        ValueKey('swipe-toggle-location-${device.uniqueKey}'),
                    onPressed: onToggleLocationDisabled,
                    backgroundColor: isLocationDisabled
                        ? scheme.primaryContainer
                        : scheme.tertiaryContainer,
                    foregroundColor: isLocationDisabled
                        ? scheme.onPrimaryContainer
                        : scheme.onTertiaryContainer,
                    icon: isLocationDisabled
                        ? M3EIcons.location_on_rounded
                        : M3EIcons.location_disabled_rounded,
                    label: isLocationDisabled ? '启用定位' : '禁用定位',
                  ),
                if (hasDeleteAction)
                  _M3ESlidableAction(
                    actionKey:
                        ValueKey('swipe-delete-location-${device.uniqueKey}'),
                    onPressed: onDeleteLocation,
                    backgroundColor: scheme.errorContainer,
                    foregroundColor: scheme.onErrorContainer,
                    icon: M3EIcons.location_off_rounded,
                    label: '删除定位',
                  ),
              ],
            )
          : null,
      child: surfaceCard,
    );
  }
}

class _M3ESlidableAction extends StatelessWidget {
  final Key? actionKey;
  final VoidCallback? onPressed;
  final Color backgroundColor;
  final Color foregroundColor;
  final IconData icon;
  final String label;

  const _M3ESlidableAction({
    this.actionKey,
    required this.onPressed,
    required this.backgroundColor,
    required this.foregroundColor,
    required this.icon,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    final theme = M3ETheme.of(context);
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        child: Material(
          key: actionKey,
          color: backgroundColor,
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed == null
                ? null
                : () {
                    M3EHaptics.trigger(M3EHapticFeedback.light);
                    onPressed!();
                    Slidable.of(context)?.close();
                  },
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      icon,
                      size: 22,
                      color: foregroundColor,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.typography.emphasized.labelSmall.copyWith(
                        color: foregroundColor,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
