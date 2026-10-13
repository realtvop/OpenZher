import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../domain/models/access_device.dart';
import '../view_models/home_view_model.dart';
import 'widgets/ble_scan_banner.dart';
import 'widgets/device_tile.dart';
import 'widgets/qr_pass_card.dart';

class HomeScreen extends StatefulWidget {
  final HomeViewModel viewModel;
  final VoidCallback onLoggedOut;

  const HomeScreen({
    super.key,
    required this.viewModel,
    required this.onLoggedOut,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late final TextEditingController _searchController;

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController(
      text: widget.viewModel.searchQuery,
    );
    _searchController.addListener(_handleSearchChanged);
    widget.viewModel.initialize();
  }

  @override
  void dispose() {
    _searchController.removeListener(_handleSearchChanged);
    _searchController.dispose();
    super.dispose();
  }

  void _handleSearchChanged() {
    widget.viewModel.updateSearchQuery(_searchController.text);
  }

  Future<void> _handleOpenDoor(AccessDevice device) async {
    final result = await widget.viewModel.openDoor(device);
    if (!mounted) return;
    M3EHaptics.trigger(
      result.isSuccess ? M3EHapticFeedback.heavy : M3EHapticFeedback.medium,
    );
    M3ESnackbar.show(
      context,
      message: '${result.message} · ${result.channelLabel}',
      duration: const Duration(seconds: 2),
    );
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
    if (confirmed == true && mounted) {
      await widget.viewModel.logout();
      if (mounted) {
        widget.onLoggedOut();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = M3ETheme.of(context);
    final scheme = theme.colorScheme;
    final emphasized = theme.typography.emphasized;

    return ListenableBuilder(
      listenable: widget.viewModel,
      builder: (context, _) {
        final vm = widget.viewModel;
        final favorites = vm.favoriteDevices;
        final nearbyBle = vm.nearbyBleMatchedDevices;
        final extraNearby =
            nearbyBle.where((d) => !d.isFavorite).toList(growable: false);
        final quickDevices = <AccessDevice>[...favorites, ...extraNearby];
        final allDevices = vm.allDevices;
        final filteredDevices = vm.filteredAllDevices;

        return Scaffold(
          backgroundColor: scheme.surface,
          appBar: M3EAppBar.top(
            backgroundColor: scheme.surface,
            title: Text(
              '开这儿',
              style: emphasized.titleLarge.copyWith(
                color: scheme.onSurface,
              ),
            ),
            actions: [
              BleScanBanner(
                isScanning: vm.isBleScanning,
                discoveredPeripherals: vm.discoveredBlePeripherals,
                matchedDeviceCount: nearbyBle.length,
                onRescan: () => vm.triggerBleScan(clearPrevious: true),
              ),
              const SizedBox(width: 4),
              M3EIconButton(
                variant: M3EIconButtonVariant.standard,
                size: M3EIconButtonSize.sm,
                onPressed: _confirmLogout,
                icon: const Icon(M3EIcons.logout_rounded, size: 20),
              ),
            ],
          ),
          body: M3ERefreshIndicator.contained(
            onRefresh: () async {
              await Future.wait([
                vm.triggerBleScan(clearPrevious: true),
                vm.loadAllData(),
              ]);
            },
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 36),
                  sliver: SliverList(
                    delegate: SliverChildListDelegate([
                      if (vm.showQrSection) ...[
                        QrPassCard(
                          qrPass: vm.qrPass,
                          isRefreshing: vm.isRefreshingQr,
                          onRefresh: vm.refreshQrCode,
                        ),
                        const SizedBox(height: 16),
                      ],
                      if (vm.isLoadingDashboard && allDevices.isEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 32),
                          child: Center(
                            child: M3ELoadingIndicator(
                              variant: M3ELoadingIndicatorVariant.contained,
                              size: 56,
                            ),
                          ),
                        )
                      else ...[
                        if (quickDevices.isNotEmpty) ...[
                          M3EList(
                            color: scheme.surfaceContainerLow,
                            outerRadius: 20,
                            innerRadius: 4,
                            gap: 2,
                            itemCount: quickDevices.length,
                            onTap: (index) =>
                                _handleOpenDoor(quickDevices[index]),
                            itemBuilder: (context, index) {
                              final device = quickDevices[index];
                              return DeviceTile(
                                device: device,
                                isOpening:
                                    vm.openingDeviceKey == device.uniqueKey,
                                recentResult:
                                    vm.recentResultFor(device.uniqueKey),
                                showFavoriteButton: false,
                              );
                            },
                          ),
                          const SizedBox(height: 12),
                        ],
                        if (allDevices.isNotEmpty)
                          M3EList(
                            color: scheme.surfaceContainerLow,
                            outerRadius: 20,
                            innerRadius: 4,
                            gap: 2,
                            itemCount: 1,
                            initiallyExpanded: vm.isAllDevicesExpanded
                                ? const <int>{0}
                                : const <int>{},
                            onExpansionChanged: (_, {required isExpanded}) {
                              if (vm.isAllDevicesExpanded != isExpanded) {
                                vm.toggleAllDevicesExpanded();
                              }
                            },
                            itemBuilder: (context, _) {
                              return M3EListItem(
                                headline: '全部门禁 (${allDevices.length})',
                                leading: M3EShapeContainer.cookie6Sided(
                                  width: 40,
                                  height: 40,
                                  color: scheme.secondaryContainer,
                                  child: Center(
                                    child: Icon(
                                      M3EIcons.door_sliding_rounded,
                                      size: 20,
                                      color: scheme.onSecondaryContainer,
                                    ),
                                  ),
                                ),
                                expanded: M3EExpandableExpanded.list(
                                  Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      M3ESearchBar(
                                        controller: _searchController,
                                        hintText: '搜索门禁',
                                        leading: const Icon(
                                          M3EIcons.search_rounded,
                                        ),
                                        showClearButton: true,
                                        expandOnFocus: false,
                                        margin: 0,
                                        focusedMargin: 0,
                                        elevation:
                                            const WidgetStatePropertyAll(0),
                                        backgroundColor: WidgetStatePropertyAll(
                                          scheme.surfaceContainerLow,
                                        ),
                                        shape: WidgetStatePropertyAll(
                                          RoundedRectangleBorder(
                                            borderRadius: BorderRadius.vertical(
                                              top: const Radius.circular(4),
                                              bottom: Radius.circular(
                                                filteredDevices.isEmpty
                                                    ? 20
                                                    : 4,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                      if (filteredDevices.isNotEmpty) ...[
                                        const SizedBox(height: 2),
                                        M3EList(
                                          embedded: true,
                                          color: scheme.surfaceContainerLow,
                                          outerRadius: 20,
                                          innerRadius: 4,
                                          gap: 2,
                                          itemCount: filteredDevices.length,
                                          onTap: (index) => _handleOpenDoor(
                                            filteredDevices[index],
                                          ),
                                          itemBuilder: (context, index) {
                                            final device =
                                                filteredDevices[index];
                                            return DeviceTile(
                                              device: device,
                                              isOpening:
                                                  vm.openingDeviceKey ==
                                                  device.uniqueKey,
                                              recentResult: vm.recentResultFor(
                                                device.uniqueKey,
                                              ),
                                              showFavoriteButton: true,
                                              onToggleFavorite: () =>
                                                  vm.toggleFavorite(device),
                                            );
                                          },
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                      ],
                    ]),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
