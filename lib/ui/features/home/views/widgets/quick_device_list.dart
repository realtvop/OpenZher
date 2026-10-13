import 'package:flutter/foundation.dart';
import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../domain/models/access_device.dart';
import '../../../../../domain/models/open_result.dart';
import 'device_tile.dart';

class QuickDeviceList extends StatefulWidget {
  final List<AccessDevice> devices;
  final String? openingDeviceKey;
  final OpenDoorResult? Function(String deviceKey) recentResultFor;
  final bool Function(String deviceKey)? hasSavedLocation;
  final bool Function(String deviceKey)? isLocationDisabled;
  final bool Function(String deviceKey)? isLocationNearby;
  final ValueChanged<AccessDevice> onOpen;
  final ValueChanged<AccessDevice>? onDeleteLocation;
  final ValueChanged<AccessDevice>? onToggleLocationDisabled;
  final ValueChanged<AccessDevice>? onToggleFavorite;
  final ValueChanged<List<String>> onReorder;

  const QuickDeviceList({
    super.key,
    required this.devices,
    required this.openingDeviceKey,
    required this.recentResultFor,
    this.hasSavedLocation,
    this.isLocationDisabled,
    this.isLocationNearby,
    required this.onOpen,
    this.onDeleteLocation,
    this.onToggleLocationDisabled,
    this.onToggleFavorite,
    required this.onReorder,
  });

  @override
  State<QuickDeviceList> createState() => _QuickDeviceListState();
}

class _QuickDeviceListState extends State<QuickDeviceList> {
  late List<AccessDevice> _previewDevices;
  String? _draggingKey;

  final Map<String, GlobalKey> _draggableKeys = {};

  GlobalKey _keyFor(String key) =>
      _draggableKeys.putIfAbsent(key, () => GlobalKey(debugLabel: 'draggable-$key'));

  @override
  void initState() {
    super.initState();
    _previewDevices = List.of(widget.devices);
  }

  @override
  void didUpdateWidget(covariant QuickDeviceList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_draggingKey == null) {
      _previewDevices = List.of(widget.devices);
    }
  }

  void _startDrag(String deviceKey) {
    setState(() {
      _draggingKey = deviceKey;
      _previewDevices = List.of(widget.devices);
    });
  }

  void _previewMove(String sourceKey, String targetKey) {
    final oldIndex = _previewDevices.indexWhere(
      (device) => device.uniqueKey == sourceKey,
    );
    final targetIndex = _previewDevices.indexWhere(
      (device) => device.uniqueKey == targetKey,
    );
    if (oldIndex < 0 || targetIndex < 0 || oldIndex == targetIndex) return;

    setState(() {
      final movedDevice = _previewDevices.removeAt(oldIndex);
      _previewDevices.insert(targetIndex, movedDevice);
    });
  }

  void _finishDrag(DraggableDetails details) {
    final orderedKeys = _previewDevices
        .map((device) => device.uniqueKey)
        .toList(growable: false);
    final originalKeys = widget.devices
        .map((device) => device.uniqueKey)
        .toList(growable: false);
    final changed = !listEquals(orderedKeys, originalKeys);

    setState(() {
      _draggingKey = null;
      if (!changed && !details.wasAccepted) {
        _previewDevices = List.of(widget.devices);
      }
    });

    if (changed) {
      widget.onReorder(orderedKeys);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = M3ETheme.of(context).colorScheme;
    return M3EList(
      color: scheme.surfaceContainerLow,
      outerRadius: 20,
      innerRadius: 4,
      gap: 2,
      itemCount: _previewDevices.length,
      onTap: (index) => widget.onOpen(_previewDevices[index]),
      itemBuilder: (context, index) {
        final device = _previewDevices[index];
        return LayoutBuilder(
          key: ValueKey('quick-device-${device.uniqueKey}'),
          builder: (context, constraints) => DragTarget<String>(
            onWillAcceptWithDetails: (details) => true,
            onMove: (details) {
              if (details.data != device.uniqueKey) {
                _previewMove(details.data, device.uniqueKey);
              }
            },
            onAcceptWithDetails: (_) {},
            builder: (context, candidates, _) {
              final tile = DeviceTile(
                device: device,
                isOpening: widget.openingDeviceKey == device.uniqueKey,
                recentResult: widget.recentResultFor(device.uniqueKey),
                hasSavedLocation:
                    widget.hasSavedLocation?.call(device.uniqueKey) ?? false,
                isLocationDisabled:
                    widget.isLocationDisabled?.call(device.uniqueKey) ?? false,
                isLocationNearby:
                    widget.isLocationNearby?.call(device.uniqueKey) ?? false,
                onDeleteLocation: widget.onDeleteLocation == null
                    ? null
                    : () => widget.onDeleteLocation!(device),
                onToggleLocationDisabled:
                    widget.onToggleLocationDisabled == null
                    ? null
                    : () => widget.onToggleLocationDisabled!(device),
                onToggleFavorite: widget.onToggleFavorite == null
                    ? null
                    : () => widget.onToggleFavorite!(device),
                showFavoriteButton: false,
                showFavoriteIcon: false,
                showLocationButton: false,
                enableSwipe: _draggingKey == null,
              );
              final highlightedTile = ColoredBox(
                color: candidates.isEmpty
                    ? const Color(0x00000000)
                    : scheme.secondaryContainer,
                child: tile,
              );
              return Semantics(
                label: device.name,
                hint: '长按并拖动以调整顺序，左右滑动查看快捷操作',
                child: LongPressDraggable<String>(
                  key: _keyFor(device.uniqueKey),
                  data: device.uniqueKey,
                  maxSimultaneousDrags: _previewDevices.length > 1 ? 1 : 0,
                  onDragStarted: () => _startDrag(device.uniqueKey),
                  onDragEnd: _finishDrag,
                  feedback: SizedBox(
                    width: constraints.maxWidth,
                    child: Material(
                      color: scheme.primaryContainer,
                      elevation: 8,
                      shadowColor: scheme.shadow,
                      borderRadius: BorderRadius.circular(16),
                      clipBehavior: Clip.antiAlias,
                      child: DeviceTile(
                        device: device,
                        isOpening: widget.openingDeviceKey == device.uniqueKey,
                        recentResult: widget.recentResultFor(device.uniqueKey),
                        hasSavedLocation: widget.hasSavedLocation
                                ?.call(device.uniqueKey) ??
                            false,
                        isLocationDisabled:
                            widget.isLocationDisabled?.call(device.uniqueKey) ??
                            false,
                        isLocationNearby: widget.isLocationNearby
                                ?.call(device.uniqueKey) ??
                            false,
                        showFavoriteButton: false,
                        showFavoriteIcon: false,
                        showLocationButton: false,
                        enableSwipe: false,
                      ),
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
