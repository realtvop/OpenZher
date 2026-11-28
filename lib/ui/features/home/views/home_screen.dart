import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../domain/models/access_device.dart';
import '../../settings/views/settings_screen.dart';
import '../view_models/home_view_model.dart';
import 'widgets/ble_scan_banner.dart';
import 'widgets/device_tile.dart';
import 'widgets/quick_device_list.dart';
import 'widgets/qr_pass_card.dart';
import 'widgets/update_banner.dart';

class HomeScreen extends StatefulWidget {
  final HomeViewModel viewModel;
  final VoidCallback onLoggedOut;
  final Future<bool> Function(Uri uri)? onOpenUrl;

  const HomeScreen({
    super.key,
    required this.viewModel,
    required this.onLoggedOut,
    this.onOpenUrl,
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
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_initialize());
    });
  }

  Future<void> _initialize() async {
    final autoUnlockResult = await widget.viewModel.initialize();
    if (!mounted) return;
    if (autoUnlockResult != null) {
      M3EHaptics.trigger(
        autoUnlockResult.isSuccess
            ? M3EHapticFeedback.heavy
            : M3EHapticFeedback.medium,
      );
      M3ESnackbar.show(
        context,
        message: autoUnlockResult.message,
        duration: const Duration(seconds: 3),
      );
    }
    unawaited(widget.viewModel.checkForUpdateSilently());
  }

  Future<void> _openReleaseUrl(Uri uri) async {
    var launched = false;
    try {
      final opener = widget.onOpenUrl;
      launched = opener != null
          ? await opener(uri)
          : await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      launched = false;
    }
    if (!mounted || launched) return;

    await Clipboard.setData(ClipboardData(text: uri.toString()));
    if (!mounted) return;
    M3ESnackbar.show(
      context,
      message: '无法打开浏览器，已复制发布页链接',
      duration: const Duration(seconds: 3),
    );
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
    if (!result.isSuccess) return;

    final capture = await widget.viewModel.captureDoorLocation(device);
    if (!mounted || capture == null) return;
    switch (capture.status) {
      case DoorLocationCaptureStatus.saved:
      case DoorLocationCaptureStatus.failed:
        M3ESnackbar.show(
          context,
          message: capture.message,
          duration: const Duration(seconds: 3),
        );
        break;
      case DoorLocationCaptureStatus.correctionSuggested:
        final shouldUpdate = await M3EDialog.show<bool>(
          context,
          dialog: M3EDialog(
            title: '更新门禁位置？',
            content: Text('${capture.message}，是否将「${device.name}」更新到当前位置？'),
            actions: [
              M3EButton.text(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('保留原位置'),
              ),
              M3EButton.tonal(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('更新位置'),
              ),
            ],
          ),
        );
        if (shouldUpdate == true && capture.location != null) {
          await widget.viewModel.applyDoorLocationCorrection(capture.location!);
          if (!mounted) return;
          M3ESnackbar.show(
            context,
            message: '已更新「${device.name}」的门禁位置',
            duration: const Duration(seconds: 2),
          );
        }
        break;
    }
  }

  Future<void> _confirmDeleteDoorLocation(AccessDevice device) async {
    final confirmed = await M3EDialog.show<bool>(
      context,
      dialog: M3EDialog(
        title: '删除门禁定位？',
        content: Text('删除「${device.name}」的已保存位置后，自动解锁将不再尝试这扇门；下次成功开门时会重新记录。'),
        actions: [
          M3EButton.text(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          M3EButton.tonal(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('删除定位'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      await widget.viewModel.deleteDoorLocation(device.uniqueKey);
      if (!mounted) return;
      M3ESnackbar.show(
        context,
        message: '已删除「${device.name}」的门禁位置',
        duration: const Duration(seconds: 2),
      );
    } catch (error) {
      if (!mounted) return;
      M3ESnackbar.show(
        context,
        message: '删除门禁位置失败：$error',
        duration: const Duration(seconds: 2),
      );
    }
  }

  Future<void> _toggleDoorLocationDisabled(AccessDevice device) async {
    final isDisabled = widget.viewModel.isDoorLocationDisabled(
      device.uniqueKey,
    );
    if (!isDisabled) {
      final confirmed = await M3EDialog.show<bool>(
        context,
        dialog: M3EDialog(
          title: '禁用门禁定位？',
          content: Text(
            '禁用「${device.name}」的定位后，它不会再自动触发开门，成功手动开门时也不会自动记录位置。已保存的位置会保留。',
          ),
          actions: [
            M3EButton.text(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('取消'),
            ),
            M3EButton.tonal(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('禁用定位'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }

    try {
      await widget.viewModel.setDoorLocationDisabled(
        device.uniqueKey,
        disabled: !isDisabled,
      );
      if (!mounted) return;
      M3ESnackbar.show(
        context,
        message: isDisabled
            ? '已为「${device.name}」启用定位'
            : '已为「${device.name}」禁用定位',
        duration: const Duration(seconds: 2),
      );
    } catch (error) {
      if (!mounted) return;
      M3ESnackbar.show(
        context,
        message: '${isDisabled ? "启用" : "禁用"}门禁定位失败：$error',
        duration: const Duration(seconds: 2),
      );
    }
  }

  Future<void> _openSettings() async {
    final version = await widget.viewModel.loadCurrentAppVersion();
    if (!mounted) return;
    final session = widget.viewModel.currentSession;
    if (session == null || session.isExpired) return;

    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => SettingsScreen(
          session: session,
          autoUnlockSettings: widget.viewModel.autoUnlockSettings,
          currentAppVersion: version,
          availableUpdate: widget.viewModel.availableUpdate,
          onCheckForUpdate: widget.viewModel.checkForUpdateManually,
          onAutoUnlockEnabledChanged: widget.viewModel.setAutoUnlockEnabled,
          onAutoUnlockRadiusChanged: widget.viewModel.setAutoUnlockRadius,
          onAutoUnlockPriorityChanged: widget.viewModel.setAutoUnlockPriority,
          onOpenUrl: widget.onOpenUrl,
          onLogout: widget.viewModel.logout,
          onLoggedOut: widget.onLoggedOut,
          isCloudSyncMode: widget.viewModel.isCloudSyncMode,
          cloudSyncConfig: widget.viewModel.cloudSyncConfig,
          readCloudSyncConfig: () => widget.viewModel.cloudSyncConfig,
          onSyncCloudNow: widget.viewModel.syncCloudSessionNow,
          onSyncToWatch: widget.viewModel.pushCloudConfigToWatch,
          onCloudLogout: (scope) => widget.viewModel.logout(scope: scope),
        ),
      ),
    );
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
        final nearbyBle = vm.nearbyBleMatchedDevices;
        final quickDevices = vm.quickDevices;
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
                tooltip: '设置',
                semanticLabel: '设置',
                onPressed: _openSettings,
                icon: const Icon(M3EIcons.settings_rounded, size: 20),
              ),
            ],
          ),
          body: M3ERefreshIndicator.contained(
            onRefresh: () async {
              await Future.wait([
                vm.triggerBleScan(clearPrevious: true),
                vm.loadAllData(),
                vm.refreshCurrentLocation(),
              ]);
            },
            child: SlidableAutoCloseBehavior(
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 36),
                  sliver: SliverList(
                    delegate: SliverChildListDelegate([
                      if (vm.availableUpdate case final update?) ...[
                        UpdateBanner(
                          release: update,
                          onUpdate: () => _openReleaseUrl(update.releaseUri),
                          onIgnore: vm.ignoreAvailableUpdate,
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (vm.showQrSection) ...[
                        QrPassCard(
                          qrPass: vm.qrPass,
                          isRefreshing: vm.isRefreshingQr,
                          onRefresh: vm.refreshQrCode,
                        ),
                        const SizedBox(height: 16),
                      ],
                      if (vm.isLoadingDashboard && allDevices.isEmpty)
                        M3ECard(
                          key: const ValueKey('dashboard-sync-placeholder'),
                          variant: M3ECardVariant.filled,
                          color: scheme.surfaceContainerLow,
                          padding: const EdgeInsets.all(20),
                          child: Row(
                            children: [
                              M3EShapeContainer.cookie6Sided(
                                width: 48,
                                height: 48,
                                color: scheme.secondaryContainer,
                                child: Center(
                                  child: Icon(
                                    M3EIcons.cloud_sync_rounded,
                                    size: 24,
                                    color: scheme.onSecondaryContainer,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 16),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '正在同步门禁',
                                      style: emphasized.bodyLarge.copyWith(
                                        color: scheme.onSurface,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      '数据到达后会自动显示',
                                      style: theme
                                          .typography
                                          .baseline
                                          .bodyMedium
                                          .copyWith(
                                            color: scheme.onSurfaceVariant,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        )
                      else if (allDevices.isEmpty)
                        M3ECard(
                          variant: M3ECardVariant.filled,
                          color: scheme.surfaceContainerLow,
                          padding: const EdgeInsets.all(20),
                          child: Text(
                            vm.errorMessage ?? '暂无可用门禁，下拉即可刷新',
                            style: theme.typography.baseline.bodyMedium
                                .copyWith(
                                  color: vm.errorMessage == null
                                      ? scheme.onSurfaceVariant
                                      : scheme.error,
                                ),
                          ),
                        )
                      else ...[
                        if (quickDevices.isNotEmpty) ...[
                          QuickDeviceList(
                            devices: quickDevices,
                            openingDeviceKey: vm.openingDeviceKey,
                            recentResultFor: vm.recentResultFor,
                            hasSavedLocation: vm.hasSavedDoorLocation,
                            isLocationDisabled: vm.isDoorLocationDisabled,
                            isLocationNearby: vm.isDoorLocationNearby,
                            onOpen: _handleOpenDoor,
                            onDeleteLocation: _confirmDeleteDoorLocation,
                            onToggleLocationDisabled:
                                _toggleDoorLocationDisabled,
                            onToggleFavorite: vm.toggleFavorite,
                            onReorder: vm.reorderQuickDevices,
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
                                        constraints: theme.searchBarTheme
                                            .constraints()
                                            .copyWith(maxWidth: double.infinity),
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
                                              hasSavedLocation: vm
                                                  .hasSavedDoorLocation(
                                                    device.uniqueKey,
                                                  ),
                                              isLocationDisabled: vm
                                                  .isDoorLocationDisabled(
                                                    device.uniqueKey,
                                                  ),
                                              onDeleteLocation: () =>
                                                  _confirmDeleteDoorLocation(
                                                    device,
                                                  ),
                                              onToggleLocationDisabled: () =>
                                                  _toggleDoorLocationDisabled(
                                                    device,
                                                  ),
                                              showFavoriteButton: false,
                                              showLocationButton: false,
                                              isLocationNearby: vm
                                                  .isDoorLocationNearby(
                                                    device.uniqueKey,
                                                  ),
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
        ),
      );
    },
  );
  }
}
