import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../../data/models/api_models.dart';
import '../../../../data/repositories/access_repository.dart';
import '../../../../data/repositories/auth_repository.dart';
import '../../../../domain/models/access_device.dart';
import '../../../../domain/models/house_info.dart';
import '../../../../domain/models/open_result.dart';
import '../../../../domain/models/qr_pass.dart';
import '../../../../domain/models/user_session.dart';

class HomeViewModel extends ChangeNotifier {
  final AccessRepository _accessRepository;
  final AuthRepository _authRepository;

  HouseInfo? _currentHouse;
  List<HouseInfo> _houses = const [];
  List<AccessDevice> _devices = const [];
  List<DiscoveredBlePeripheral> _discoveredBlePeripherals = const [];
  PodConfigDto _podConfig = const PodConfigDto();
  QrPass? _qrPass;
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

  StreamSubscription<List<DiscoveredBlePeripheral>>? _blePeripheralsSub;
  StreamSubscription<bool>? _bleScanningSub;

  HomeViewModel({
    required AccessRepository accessRepository,
    required AuthRepository authRepository,
  })  : _accessRepository = accessRepository,
        _authRepository = authRepository;

  HouseInfo? get currentHouse => _currentHouse;
  List<HouseInfo> get houses => _houses;
  List<AccessDevice> get allDevices => _devices;
  List<DiscoveredBlePeripheral> get discoveredBlePeripherals =>
      _discoveredBlePeripherals;
  QrPass? get qrPass => _qrPass;
  bool get showQrSection => _podConfig.hasQrCode || _qrPass != null;

  bool get isLoadingDashboard => _isLoadingDashboard;
  bool get isRefreshingQr => _isRefreshingQr;
  bool get isBleScanning => _isBleScanning;
  bool get isAllDevicesExpanded => _isAllDevicesExpanded;
  String get searchQuery => _searchQuery;
  String? get openingDeviceKey => _openingDeviceKey;
  String? get errorMessage => _errorMessage;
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

  /// Immediately starts BLE scan and loads QR code + devices upon entering Home.
  Future<void> initialize() async {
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

    // 1. Restore access metadata synchronously so doors are immediately usable.
    final cachedSnapshot = _accessRepository.getCachedDashboard();
    if (cachedSnapshot != null) {
      _applyDashboardSnapshot(cachedSnapshot);
      _qrPass = _accessRepository.getCachedQrPass(
        cachedSnapshot.currentHouse.projectCode,
      );
      notifyListeners();
    }

    // 2. Start BLE scan immediately without waiting for network.
    unawaited(triggerBleScan(clearPrevious: true));

    // 3. Refresh cached metadata and QR code from the server.
    await loadAllData();
  }

  Future<void> triggerBleScan({bool clearPrevious = false}) async {
    await _accessRepository.startBleScan(
      timeout: const Duration(seconds: 6),
      clearPrevious: clearPrevious,
    );
  }

  Future<void> loadAllData({HouseInfo? selectedHouse}) async {
    _isLoadingDashboard = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final snapshot = await _accessRepository.loadDashboard(
        selectedHouse: selectedHouse ?? _currentHouse,
      );
      _applyDashboardSnapshot(snapshot);

      // Emit cached QR pass first for instant display (§5.8)
      final cachedQr =
          _accessRepository.getCachedQrPass(snapshot.currentHouse.projectCode);
      if (cachedQr != null && _qrPass == null) {
        _qrPass = cachedQr;
        notifyListeners();
      }

      // Refresh QR pass in parallel
      unawaited(refreshQrCode());
    } catch (e) {
      _errorMessage = '加载门禁数据失败：$e';
    } finally {
      _isLoadingDashboard = false;
      notifyListeners();
    }
  }

  void _applyDashboardSnapshot(AccessDashboardSnapshot snapshot) {
    _currentHouse = snapshot.currentHouse;
    _houses = snapshot.houses;
    _devices = snapshot.devices;
    _podConfig = snapshot.podConfig;
    _userMobile = snapshot.userMobile;
    _userDisplayName = snapshot.userDisplayName;
  }

  Future<void> refreshQrCode() async {
    final house = _currentHouse;
    if (house == null || _isRefreshingQr) return;

    _isRefreshingQr = true;
    notifyListeners();

    try {
      _qrPass = await _accessRepository.refreshQrPass(
        house: house,
        podConfig: _podConfig,
      );
    } catch (e) {
      // Keep cached QR pass if available, or surface error if none
      if (_qrPass == null) {
        _errorMessage = '获取通行二维码失败：$e';
      }
    } finally {
      _isRefreshingQr = false;
      notifyListeners();
    }
  }

  Future<void> selectHouse(HouseInfo house) async {
    if (_currentHouse?.houseCode == house.houseCode) return;
    _qrPass = _accessRepository.getCachedQrPass(house.projectCode);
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
  }

  Future<OpenDoorResult> openDoor(
    AccessDevice device, {
    OpenChannel? preferredChannel,
  }) async {
    final house = _currentHouse ??
        const HouseInfo(
          houseCode: '',
          houseName: '',
          buildingCode: '',
          buildingName: '',
          projectCode: '',
          projectName: '',
        );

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

  Future<void> logout() async {
    await _accessRepository.stopBleScan();
    await _authRepository.logout();
    _accessRepository.clearCachedState();
  }

  @override
  void dispose() {
    _blePeripheralsSub?.cancel();
    _bleScanningSub?.cancel();
    super.dispose();
  }
}
