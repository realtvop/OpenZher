import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../domain/models/access_device.dart';
import '../../../../../domain/models/open_result.dart';
import 'device_tile.dart';

class QuickDeviceList extends StatelessWidget {
  final List<AccessDevice> devices;
  final String? openingDeviceKey;
  final OpenDoorResult? Function(String deviceKey) recentResultFor;
  final ValueChanged<AccessDevice> onOpen;
  final ValueChanged<List<String>> onReorder;

  const QuickDeviceList({
    super.key,
    required this.devices,
    required this.openingDeviceKey,
    required this.recentResultFor,
    required this.onOpen,
    required this.onReorder,
  });

  void _moveDevice(String sourceKey, int targetIndex) {
    final orderedKeys = devices.map((device) => device.uniqueKey).toList();
    final oldIndex = orderedKeys.indexOf(sourceKey);
    if (oldIndex < 0 || oldIndex == targetIndex) return;
    final movedKey = orderedKeys.removeAt(oldIndex);
    orderedKeys.insert(targetIndex, movedKey);
    onReorder(orderedKeys);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = M3ETheme.of(context).colorScheme;
    return M3EList(
      color: scheme.surfaceContainerLow,
      outerRadius: 20,
      innerRadius: 4,
      gap: 2,
      itemCount: devices.length,
      onTap: (index) => onOpen(devices[index]),
      itemBuilder: (context, index) {
        final device = devices[index];
        return LayoutBuilder(
          key: ValueKey('quick-device-${device.uniqueKey}'),
          builder: (context, constraints) => DragTarget<String>(
            onWillAcceptWithDetails: (details) =>
                details.data != device.uniqueKey,
            onAcceptWithDetails: (details) => _moveDevice(details.data, index),
            builder: (context, candidates, _) {
              final tile = DeviceTile(
                device: device,
                isOpening: openingDeviceKey == device.uniqueKey,
                recentResult: recentResultFor(device.uniqueKey),
                showFavoriteButton: false,
              );
              final highlightedTile = ColoredBox(
                color: candidates.isEmpty
                    ? const Color(0x00000000)
                    : scheme.secondaryContainer,
                child: tile,
              );
              return Semantics(
                label: device.name,
                hint: '长按并拖动到另一张门禁卡片以调整顺序',
                child: LongPressDraggable<String>(
                  data: device.uniqueKey,
                  maxSimultaneousDrags: devices.length > 1 ? 1 : 0,
                  feedback: SizedBox(
                    width: constraints.maxWidth,
                    child: Material(
                      color: scheme.primaryContainer,
                      elevation: 8,
                      shadowColor: scheme.shadow,
                      borderRadius: BorderRadius.circular(16),
                      clipBehavior: Clip.antiAlias,
                      child: tile,
                    ),
                  ),
                  childWhenDragging: Opacity(
                    opacity: 0.3,
                    child: highlightedTile,
                  ),
                  child: highlightedTile,
                ),
              );
            },
          ),
        );
      },
    );
  }
}
