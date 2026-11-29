import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../../data/models/api_models.dart';
import '../../../../data/repositories/access_repository.dart';
import '../../../../data/repositories/auth_repository.dart';
import '../../../../data/services/app_update_service.dart';
import '../../../../data/services/location_service.dart';
import '../../../../data/services/watch_sync_service.dart';
import '../../../../domain/models/access_device.dart';
import '../../../../domain/models/app_update.dart';
import '../../../../domain/models/auto_unlock_settings.dart';
import '../../../../domain/models/cloud_sync.dart';
import '../../../../domain/models/house_info.dart';
import '../../../../domain/models/open_result.dart';
import '../../../../domain/models/qr_pass.dart';
import '../../../../domain/models/user_session.dart';

class AutoUnlockLaunchResult {
  final bool isSuccess;
  final String message;

  const AutoUnlockLaunchResult({
    required this.isSuccess,
    required this.message,
  });
}

enum DoorLocationCaptureStatus { saved, correctionSuggested, failed }

class DoorLocationCaptureResult {
  final DoorLocationCaptureStatus status;
  final DoorLocation? location;
  final double? distanceMeters;
  final String message;

  const DoorLocationCaptureResult({
    required this.status,
    required this.message,
    this.location,
    this.distanceMeters,
  });
}

class _LocationLookup {
  final DeviceLocation? location;
  final String? error;

  const _LocationLookup.location(this.location) : error = null;

  const _LocationLookup.error(this.error) : location = null;
}

class HomeViewModel extends ChangeNotifier {
  final AccessRepository _accessRepository;
  final AuthRepository _authRepository;
  final LocationProvider _locationProvider;
  final AppUpdateService? _updateService;
  final WatchSyncService _watchSyncService;
  final String? _sessionUserId;
  AccessDashboardSnapshot? _cachedLaunchDashboard;

  HouseInfo? _currentHouse;
  List<HouseInfo> _houses = const [];
  List<AccessDevice> _devices = const [];
  List<DiscoveredBlePeripheral> _discoveredBlePeripherals = const [];
  HouseInfo? _qrHouse;
  PodConfigDto _podConfig = const PodConfigDto();
  QrPass? _qrPass;
  int _dashboardLoadId = 0;
  int _qrRefreshId = 0;
  String _userMobile = '';
  String _userDisplayName = '';

  bool _isLoadingDashboard = false;
  bool _isRefreshingQr = false;
  bool _isBleScanning = false;
  bool _isAllDevicesExpanded = false;
  String _searchQuery = '';
  String? _openingDeviceKey;
  String? _errorMessage;
  final Map<String, OpenDoorResult> _recentOpenResults = {};
  List<String> _quickDeviceOrder = const [];
  late AutoUnlockSettings _autoUnlockSettings;
  DeviceLocation? _currentDeviceLocation;
  bool _hasInitialized = false;
  AppReleaseInfo? _availableUpdate;
  bool _isCheckingUpdate = false;
  bool _hasCheckedUpdateSilently = false;
  bool _isDisposed = false;
  bool _isSyncingCloud = false;

  StreamSubscription<List<DiscoveredBlePeripheral>>? _blePeripheralsSub;
  StreamSubscription<bool>? _bleScanningSub;

  HomeViewModel({
    required AccessRepository accessRepository,
    required AuthRepository authRepository,
    required LocationProvider locationProvider,
    AppUpdateService? updateService,
    WatchSyncService? watchSyncService,
  }) : _accessRepository = accessRepository,
       _authRepository = authRepository,
       _locationProvider = locationProvider,
       _updateService = updateService,
       _watchSyncService = watchSyncService ?? WatchSyncService(),
       _sessionUserId = authRepository.currentSession?.userId {
    _autoUnlockSettings = _accessRepository.getAutoUnlockSettings();
    final cached = _accessRepository.getCachedDashboard();
    _cachedLaunchDashboard = cached;
    if (cached == null) {
      _isLoadingDashboard = true;
    } else {
      _applyDashboardSnapshot(cached);
      _setQrContext(cached.currentHouse, cached.podConfig);
    }
  }

  HouseInfo? get currentHouse => _currentHouse;
  List<HouseInfo> get houses => _houses;
  List<AccessDevice> get allDevices => _devices;
  List<DiscoveredBlePeripheral> get discoveredBlePeripherals =>
      _discoveredBlePeripherals;
  QrPass? get qrPass => _qrPass;
  bool get showQrSection =>
      (_qrHouse != null && _podConfig.hasQrCode) || _qrPass != null;

  bool get isLoadingDashboard => _isLoadingDashboard;
  bool get isRefreshingQr => _isRefreshingQr;
  bool get isBleScanning => _isBleScanning;
  bool get isAllDevicesExpanded => _isAllDevicesExpanded;
  String get searchQuery => _searchQuery;
  String? get openingDeviceKey => _openingDeviceKey;
  String? get errorMessage => _errorMessage;
  AutoUnlockSettings get autoUnlockSettings => _autoUnlockSettings;
  DeviceLocation? get currentDeviceLocation => _currentDeviceLocation;
  AppVersion get currentAppVersion =>
      _updateService?.currentVersion ?? AppVersion.unknown;
  Future<AppVersion> loadCurrentAppVersion() async =>
      await _updateService?.loadCurrentVersion() ?? AppVersion.unknown;
  AppReleaseInfo? get availableUpdate => _availableUpdate;
  bool get isCheckingUpdate => _isCheckingUpdate;
  bool get isCloudSyncMode => _authRepository.isCloudSyncMode;
  CloudSyncConfig? get cloudSyncConfig => _authRepository.cloudSyncConfig;
  bool get isSyncingCloud => _isSyncingCloud;

  bool hasSavedDoorLocation(String deviceKey) =>
      _autoUnlockSettings.doorLocations.containsKey(deviceKey);

  bool isDoorLocationDisabled(String deviceKey) =>
      _autoUnlockSettings.disabledDoorLocationKeys.contains(deviceKey);

  bool isDoorLocationNearby(String deviceKey) {
    if (isDoorLocationDisabled(deviceKey)) return false;
    final current = _currentDeviceLocation;
    if (current == null) return false;
    final saved = _autoUnlockSettings.doorLocations[deviceKey];
    if (saved == null) return false;
    final distance = distanceBetweenCoordinates(
      latitudeA: current.latitude,
      longitudeA: current.longitude,
      latitudeB: saved.latitude,
      longitudeB: saved.longitude,
    );
    return distance <= _autoUnlockSettings.radiusMeters;
  }

  @visibleForTesting
  void setCurrentDeviceLocationForTest(DeviceLocation? location) {
    _currentDeviceLocation = location;
    notifyListeners();
  }
  UserSession? get currentSession {
    final session = _authRepository.currentSession;
    if (session == null) return null;
    return session.copyWith(
      mobile: _userMobile.isEmpty ? session.mobile : _userMobile,
      nickname: _userDisplayName.isEmpty ? session.nickname : _userDisplayName,
    );
  }

  List<AccessDevice> get favoriteDevices =>
      _devices.where((d) => d.isFavorite).toList();

  List<AccessDevice> get nearbyBleMatchedDevices =>
      _devices.where((d) => d.isBleNearby).toList();

  List<AccessDevice> get quickDevices {
    final favorites = favoriteDevices;
    final nearby = nearbyBleMatchedDevices;
    final base = <AccessDevice>[
      ...favorites,
      ...nearby.where((device) => !device.isFavorite),
    ];
    final byKey = {for (final device in base) device.uniqueKey: device};
    final ordered = <AccessDevice>[];
    for (final key in _quickDeviceOrder) {
      final device = byKey.remove(key);
      if (device != null) ordered.add(device);
    }
    return [...ordered, ...byKey.values];
  }

  List<AccessDevice> get filteredAllDevices {
    final query = _searchQuery.trim().toLowerCase();
    if (query.isEmpty) return _devices;
    return _devices.where((d) {
      return d.name.toLowerCase().contains(query) ||
          d.vendorLabel.toLowerCase().contains(query) ||
          d.code.toLowerCase().contains(query);
    }).toList();
  }

  OpenDoorResult? recentResultFor(String uniqueKey) =>
      _recentOpenResults[uniqueKey];

  /// Starts BLE, launch auto-unlock, and the dashboard refresh after layout.
  Future<AutoUnlockLaunchResult?> initialize() async {
    if (_hasInitialized || _isDisposed) return null;
    _hasInitialized = true;

    _blePeripheralsSub ??=
        _accessRepository.discoveredBleStream.listen((peripherals) {
      _discoveredBlePeripherals = peripherals;
      if (_devices.isNotEmpty) {
        _devices = _accessRepository.attachBleMatches(_devices);
      }
      notifyListeners();
    });

    _bleScanningSub ??=
        _accessRepository.isBleScanningStream.listen((scanning) {
      _isBleScanning = scanning;
      notifyListeners();
    });

    final cachedSnapshot = _cachedLaunchDashboard;
    _cachedLaunchDashboard = null;

    if (isCloudSyncMode) {
      unawaited(_watchSyncService.syncIfAvailable(cloudSyncConfig));
    }
    unawaited(triggerBleScan(clearPrevious: true));
    final launchLocationFuture = _autoUnlockSettings.enabled
        ? _readLaunchLocation()
        : null;
    final dashboardFuture = _loadAllData();
    if (launchLocationFuture == null) {
      await dashboardFuture;
      return null;
    }

    final lookup = await launchLocationFuture;
    if (_isDisposed) return null;
    if (lookup.error != null) {
      unawaited(dashboardFuture);
      return AutoUnlockLaunchResult(
        isSuccess: false,
        message: '自动解锁未执行：${lookup.error}',
      );
    }

    if (cachedSnapshot != null) {
      unawaited(dashboardFuture);
      return _attemptAutoUnlock(
        lookup.location!,
        devices: cachedSnapshot.devices,
        house: cachedSnapshot.currentHouse,
      );
    }
    await dashboardFuture;
    if (_isDisposed) return null;
    return _attemptAutoUnlock(lookup.location!);
  }

  Future<_LocationLookup> _readLaunchLocation() async {
    try {
      return _LocationLookup.location(
        await _locationProvider.getCurrentLocation(),
      );
    } catch (error) {
      return _LocationLookup.error(error.toString());
    }
  }

  Future<AutoUnlockLaunchResult?> _attemptAutoUnlock(
    DeviceLocation currentLocation, {
    List<AccessDevice>? devices,
    HouseInfo? house,
  }) async {
    _currentDeviceLocation = currentLocation;
    AccessDevice? nearestDevice;
    var nearestDistance = double.infinity;

    for (final device in devices ?? _devices) {
      if (isDoorLocationDisabled(device.uniqueKey)) continue;
      final saved = _autoUnlockSettings.doorLocations[device.uniqueKey];
      if (saved == null) continue;
      final distance = distanceBetweenCoordinates(
        latitudeA: currentLocation.latitude,
        longitudeA: currentLocation.longitude,
        latitudeB: saved.latitude,
        longitudeB: saved.longitude,
      );
      if (distance <= _autoUnlockSettings.radiusMeters &&
          distance < nearestDistance) {
        nearestDevice = device;
        nearestDistance = distance;
      }
    }

    if (nearestDevice == null) return null;
    final openingHouse = house ?? _houseForOpening();
    _openingDeviceKey = nearestDevice.uniqueKey;
    _recentOpenResults.remove(nearestDevice.uniqueKey);
    notifyListeners();

    try {
      final result = await _accessRepository.openDoorWithPriority(
        device: nearestDevice,
        house: openingHouse,
        priority: _autoUnlockSettings.priority,
      );
      _recentOpenResults[nearestDevice.uniqueKey] = result;
      return AutoUnlockLaunchResult(
        isSuccess: result.isSuccess,
        message: '自动解锁：${result.message} · ${result.channelLabel}',
      );
    } finally {
      _openingDeviceKey = null;
      notifyListeners();
    }
  }

  Future<void> triggerBleScan({bool clearPrevious = false}) async {
    await _accessRepository.startBleScan(
      timeout: const Duration(seconds: 6),
      clearPrevious: clearPrevious,
    );
  }

  Future<bool> _canLoadAuthenticatedData() async {
    var session = _authRepository.currentSession;
    if (session?.isExpired == true) {
      session = await _authRepository.refreshSessionIfNeeded();
    }
    return !_isDisposed &&
        session?.userId == _sessionUserId &&
        session?.isExpired != true;
  }

  Future<void> loadAllData({HouseInfo? selectedHouse}) =>
      _loadAllData(selectedHouse: selectedHouse ?? _currentHouse);

  Future<void> _loadAllData({HouseInfo? selectedHouse}) async {
    if (_isDisposed) return;
    final loadId = ++_dashboardLoadId;
    bool isCurrentLoad() => !_isDisposed && loadId == _dashboardLoadId;
    _isLoadingDashboard = true;
    _errorMessage = null;
    notifyListeners();

    try {
      if (!await _canLoadAuthenticatedData() || !isCurrentLoad()) return;
      if (_authRepository.isCloudSyncMode) {
        await _authRepository.syncCloudPreferences();
        if (!isCurrentLoad()) return;
        reloadSyncedPreferencesFromStorage();
      }
      final snapshot = await _accessRepository.loadDashboard(
        selectedHouse: selectedHouse,
        onQrRefreshReady: (house, config, refresh) {
          if (!isCurrentLoad()) return;
          _setQrContext(house, config);
          unawaited(_refreshQrCode(refresh));
        },
      );
      if (isCurrentLoad()) _applyDashboardSnapshot(snapshot);
    } catch (e) {
      if (isCurrentLoad()) _errorMessage = '加载门禁数据失败：$e';
    } finally {
      if (isCurrentLoad()) {
        _isLoadingDashboard = false;
        notifyListeners();
      }
    }
  }

  void _applyDashboardSnapshot(AccessDashboardSnapshot snapshot) {
    _currentHouse = snapshot.currentHouse;
    _houses = snapshot.houses;
    _devices = _accessRepository.applyFavoritesFromStorage(
      snapshot.devices,
      snapshot.currentHouse.projectCode,
    );
    _userMobile = snapshot.userMobile;
    _userDisplayName = snapshot.userDisplayName;
    _quickDeviceOrder = _accessRepository.getQuickDeviceOrder(
      snapshot.currentHouse.projectCode,
    );
  }

  void reloadSyncedPreferencesFromStorage() {
    final projectCode = _currentHouse?.projectCode ?? '';
    _autoUnlockSettings = _accessRepository.getAutoUnlockSettings();
    _quickDeviceOrder = _accessRepository.getQuickDeviceOrder(projectCode);
    _devices = _accessRepository.applyFavoritesFromStorage(
      _devices,
      projectCode,
    );
    notifyListeners();
  }

  void _setQrContext(HouseInfo house, PodConfigDto config) {
    if (_qrHouse?.houseCode != house.houseCode ||
        _qrHouse?.projectCode != house.projectCode ||
        _podConfig.usesNewEncryptInfoQr != config.usesNewEncryptInfoQr) {
      _qrRefreshId++;
      _isRefreshingQr = false;
      _qrPass = _qrHouse?.projectCode == house.projectCode
          ? null
          : _accessRepository.getCachedQrPass(house.projectCode);
    }
    _qrHouse = house;
    _podConfig = config;
  }

  Future<void> refreshQrCode() => _refreshQrCode();

  Future<void> _refreshQrCode([Future<QrPass> Function()? refresh]) async {
    final house = _qrHouse;
    if (_isDisposed || house == null || _isRefreshingQr) return;

    final refreshId = ++_qrRefreshId;
    bool isCurrentRefresh() => !_isDisposed && refreshId == _qrRefreshId;
    _isRefreshingQr = true;
    notifyListeners();

    try {
      if (!await _canLoadAuthenticatedData() || !isCurrentRefresh()) return;
      final qrPass =
          await (refresh?.call() ??
              _accessRepository.refreshQrPass(
                house: house,
                podConfig: _podConfig,
              ));
      if (isCurrentRefresh()) _qrPass = qrPass;
    } catch (e) {
      // Keep cached QR pass if available, or surface error if none
      if (isCurrentRefresh() && _qrPass == null) {
        _errorMessage = '获取通行二维码失败：$e';
      }
    } finally {
      if (isCurrentRefresh()) {
        _isRefreshingQr = false;
        notifyListeners();
      }
    }
  }

  Future<void> selectHouse(HouseInfo house) async {
    if (_currentHouse?.houseCode == house.houseCode) return;
    await loadAllData(selectedHouse: house);
  }

  void toggleAllDevicesExpanded() {
    _isAllDevicesExpanded = !_isAllDevicesExpanded;
    notifyListeners();
  }

  void updateSearchQuery(String query) {
    if (_searchQuery == query) return;
    _searchQuery = query;
    notifyListeners();
  }

  Future<void> toggleFavorite(AccessDevice device) async {
    final projectCode = _currentHouse?.projectCode ?? '';
    final favorites = await _accessRepository.toggleFavoriteDevice(
      projectCode: projectCode,
      uniqueKey: device.uniqueKey,
    );
    _devices = _devices
        .map((d) => d.copyWith(isFavorite: favorites.contains(d.uniqueKey)))
        .toList();
    notifyListeners();
    unawaited(_authRepository.pushCloudPreferences());
  }

  Future<void> reorderQuickDevices(List<String> orderedKeys) async {
    final currentKeys = quickDevices.map((device) => device.uniqueKey).toSet();
    final seen = <String>{};
    final normalized = [
      ...orderedKeys.where((key) => currentKeys.contains(key) && seen.add(key)),
      ...quickDevices
          .map((device) => device.uniqueKey)
          .where((key) => seen.add(key)),
      ..._quickDeviceOrder.where((key) => !currentKeys.contains(key)),
    ];
    final projectCode = _currentHouse?.projectCode ?? '';
    await _accessRepository.saveQuickDeviceOrder(projectCode, normalized);
    _quickDeviceOrder = normalized;
    notifyListeners();
    unawaited(_authRepository.pushCloudPreferences());
  }

  Future<OpenDoorResult> openDoor(
    AccessDevice device, {
    OpenChannel? preferredChannel,
  }) async {
    final house = _houseForOpening();

    _openingDeviceKey = device.uniqueKey;
    _recentOpenResults.remove(device.uniqueKey);
    notifyListeners();

    try {
      final result = await _accessRepository.openDoor(
        device: device,
        house: house,
        preferredChannel: preferredChannel,
      );
      _recentOpenResults[device.uniqueKey] = result;
      return result;
    } finally {
      _openingDeviceKey = null;
      notifyListeners();
    }
  }

  HouseInfo _houseForOpening() =>
      _currentHouse ??
      const HouseInfo(
        houseCode: '',
        houseName: '',
        buildingCode: '',
        buildingName: '',
        projectCode: '',
        projectName: '',
      );

  Future<DoorLocationCaptureResult?> captureDoorLocation(
    AccessDevice device,
  ) async {
    if (!_autoUnlockSettings.enabled ||
        isDoorLocationDisabled(device.uniqueKey)) {
      return null;
    }

    try {
      final current = await _locationProvider.getCurrentLocation();
      if (isDoorLocationDisabled(device.uniqueKey)) return null;
      _currentDeviceLocation = current;
      final location = DoorLocation(
        deviceKey: device.uniqueKey,
        deviceName: device.name,
        latitude: current.latitude,
        longitude: current.longitude,
        accuracyMeters: current.accuracyMeters,
        savedAt: DateTime.now().toUtc(),
      );
      final previous = _autoUnlockSettings.doorLocations[device.uniqueKey];
      if (previous == null) {
        await _saveDoorLocation(location);
        return DoorLocationCaptureResult(
          status: DoorLocationCaptureStatus.saved,
          location: location,
          message: '已记录「${device.name}」的门禁位置',
        );
      }

      final distance = distanceBetweenCoordinates(
        latitudeA: previous.latitude,
        longitudeA: previous.longitude,
        latitudeB: location.latitude,
        longitudeB: location.longitude,
      );
      if (distance > _autoUnlockSettings.correctionThresholdMeters) {
        return DoorLocationCaptureResult(
          status: DoorLocationCaptureStatus.correctionSuggested,
          location: location,
          distanceMeters: distance,
          message: '当前开门位置与已保存位置相差约 ${distance.round()} 米',
        );
      }
      return null;
    } catch (error) {
      return DoorLocationCaptureResult(
        status: DoorLocationCaptureStatus.failed,
        message: '门禁位置记录失败：$error',
      );
    }
  }

  Future<void> applyDoorLocationCorrection(DoorLocation location) {
    if (isDoorLocationDisabled(location.deviceKey)) {
      return Future.value();
    }
    _currentDeviceLocation = DeviceLocation(
      latitude: location.latitude,
      longitude: location.longitude,
      accuracyMeters: location.accuracyMeters,
    );
    return _saveDoorLocation(location);
  }

  Future<void> refreshCurrentLocation() async {
    if (!_autoUnlockSettings.enabled &&
        _autoUnlockSettings.doorLocations.isEmpty) {
      return;
    }
    try {
      final location = await _locationProvider.getCurrentLocation();
      _currentDeviceLocation = location;
      notifyListeners();
    } catch (_) {
      // Ignore location fetch failures gracefully.
    }
  }

  Future<void> deleteDoorLocation(String deviceKey) async {
    if (!hasSavedDoorLocation(deviceKey)) return;
    final updated = _autoUnlockSettings.withoutDoorLocation(deviceKey);
    await _accessRepository.saveAutoUnlockSettings(updated);
    _autoUnlockSettings = updated;
    notifyListeners();
    unawaited(_authRepository.pushCloudPreferences());
  }

  Future<void> setDoorLocationDisabled(
    String deviceKey, {
    required bool disabled,
  }) async {
    if (isDoorLocationDisabled(deviceKey) == disabled) return;
    final updated = _autoUnlockSettings.withDoorLocationDisabled(
      deviceKey,
      disabled: disabled,
    );
    await _accessRepository.saveAutoUnlockSettings(updated);
    _autoUnlockSettings = updated;
    notifyListeners();
    unawaited(_authRepository.pushCloudPreferences());
  }

  Future<void> _saveDoorLocation(DoorLocation location) async {
    if (isDoorLocationDisabled(location.deviceKey)) return;
    final updated = _autoUnlockSettings.withDoorLocation(location);
    await _accessRepository.saveAutoUnlockSettings(updated);
    _autoUnlockSettings = updated;
    notifyListeners();
    unawaited(_authRepository.pushCloudPreferences());
  }

  Future<String?> setAutoUnlockEnabled(bool enabled) async {
    try {
      if (enabled) await _locationProvider.ensurePermission();
      final updated = _autoUnlockSettings.copyWith(enabled: enabled);
      await _accessRepository.saveAutoUnlockSettings(updated);
      _autoUnlockSettings = updated;
      notifyListeners();
      return null;
    } catch (error) {
      return error.toString();
    }
  }

  Future<void> setAutoUnlockRadius(double radiusMeters) async {
    final updated = _autoUnlockSettings.copyWith(radiusMeters: radiusMeters);
    await _accessRepository.saveAutoUnlockSettings(updated);
    _autoUnlockSettings = updated;
    notifyListeners();
  }

  Future<void> setAutoUnlockPriority(AutoUnlockPriority priority) async {
    final updated = _autoUnlockSettings.copyWith(priority: priority);
    await _accessRepository.saveAutoUnlockSettings(updated);
    _autoUnlockSettings = updated;
    notifyListeners();
  }

  Future<void> checkForUpdateSilently() async {
    final updateService = _updateService;
    if (updateService == null || _hasCheckedUpdateSilently) return;
    _hasCheckedUpdateSilently = true;

    final release = await updateService.checkForUpdateSilently();
    if (_isDisposed || release == null) return;
    _availableUpdate = release;
    notifyListeners();
  }

  Future<UpdateCheckResult> checkForUpdateManually() async {
    final updateService = _updateService;
    if (updateService == null) {
      return const UpdateCheckResult.failed('当前环境不支持检查更新');
    }
    if (_isCheckingUpdate) {
      return const UpdateCheckResult.failed('正在检查更新，请稍候');
    }

    _isCheckingUpdate = true;
    notifyListeners();
    try {
      final result = await updateService.checkForUpdateManually();
      if (!_isDisposed) {
        if (result.status == UpdateCheckStatus.updateAvailable) {
          _availableUpdate = result.release;
        } else if (result.status == UpdateCheckStatus.upToDate) {
          _availableUpdate = null;
        }
      }
      return result;
    } finally {
      _isCheckingUpdate = false;
      if (!_isDisposed) {
        notifyListeners();
      }
    }
  }

  Future<void> ignoreAvailableUpdate() async {
    final release = _availableUpdate;
    if (release == null) return;
    _availableUpdate = null;
    if (!_isDisposed) {
      notifyListeners();
    }
    await _updateService?.ignoreRelease(release);
  }

  Future<CloudManualSyncResult> syncCloudSessionNow() async {
    final previous = cloudSyncConfig;
    if (previous == null) {
      return const CloudManualSyncResult(
        status: CloudManualSyncStatus.failed,
        message: '尚未启用云同步',
      );
    }
    if (_isSyncingCloud) {
      return const CloudManualSyncResult(
        status: CloudManualSyncStatus.failed,
        message: '正在同步，请稍候',
      );
    }

    _isSyncingCloud = true;
    notifyListeners();
    try {
      final session = await _authRepository.syncCloudSession(
        force: true,
        throwOnError: true,
      );
      if (!isCloudSyncMode) {
        await _accessRepository.stopBleScan();
        _accessRepository.clearCachedState();
        return const CloudManualSyncResult(
          status: CloudManualSyncStatus.sessionCleared,
          message: '云端会话已清除',
        );
      }
      final prefsUpdated = await _authRepository.syncCloudPreferences(
        force: true,
        throwOnError: true,
      );
      reloadSyncedPreferencesFromStorage();
      final current = cloudSyncConfig;
      unawaited(_watchSyncService.syncIfAvailable(current));
      final unchanged =
          current?.syncedVersion == previous.syncedVersion &&
          current?.lastRefreshStatus == previous.lastRefreshStatus &&
          current?.lastRefreshErrorCode == previous.lastRefreshErrorCode;
      return CloudManualSyncResult(
        status: prefsUpdated
            ? CloudManualSyncStatus.synced
            : unchanged
            ? CloudManualSyncStatus.upToDate
            : CloudManualSyncStatus.synced,
        message: prefsUpdated
            ? '云端偏好已同步'
            : unchanged
            ? '会话已是最新'
            : '云端会话已同步',
        session: session,
      );
    } on CloudSyncException catch (error) {
      return CloudManualSyncResult(
        status: CloudManualSyncStatus.failed,
        message: error.message,
      );
    } catch (_) {
      return const CloudManualSyncResult(
        status: CloudManualSyncStatus.failed,
        message: '同步云端会话失败',
      );
    } finally {
      _isSyncingCloud = false;
      notifyListeners();
    }
  }

  Future<String> pushCloudConfigToWatch() async {
    final config = cloudSyncConfig;
    if (!isCloudSyncMode || config == null) {
      return '尚未启用云同步';
    }
    final result = await _watchSyncService.pushPairingConfig(config);
    return result.message;
  }

  Future<void> logout({CloudLogoutScope scope = CloudLogoutScope.localOnly}) async {
    await _accessRepository.stopBleScan();
    await _authRepository.logout(scope: scope);
    _accessRepository.clearCachedState();
  }

  @override
  void notifyListeners() {
    if (!_isDisposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _blePeripheralsSub?.cancel();
    _bleScanningSub?.cancel();
    super.dispose();
  }
}
