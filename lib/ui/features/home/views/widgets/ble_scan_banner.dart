import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../domain/models/access_device.dart';

class BleScanBanner extends StatelessWidget {
  final bool isScanning;
  final List<DiscoveredBlePeripheral> discoveredPeripherals;
  final int matchedDeviceCount;
  final VoidCallback onRescan;

  const BleScanBanner({
    super.key,
    required this.isScanning,
    required this.discoveredPeripherals,
    required this.matchedDeviceCount,
    required this.onRescan,
  });

  @override
  Widget build(BuildContext context) {
    final hasNearby = discoveredPeripherals.isNotEmpty;
    final count = matchedDeviceCount > 0
        ? matchedDeviceCount
        : discoveredPeripherals.length;

    return M3EChip(
      type: M3EChipType.filter,
      selected: isScanning || hasNearby,
      leading: isScanning
          ? const M3ELoadingIndicator(size: 24)
          : Icon(
              hasNearby
                  ? M3EIcons.bluetooth_connected_rounded
                  : M3EIcons.bluetooth_searching_rounded,
              size: 18,
            ),
      label: isScanning
          ? '蓝牙扫描'
          : hasNearby
              ? '蓝牙 $count'
              : '蓝牙',
      onPressed: isScanning
          ? null
          : () {
              M3EHaptics.trigger(M3EHapticFeedback.light);
              onRescan();
            },
    );
  }
}
