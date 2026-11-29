import 'dart:async';

import '../../domain/models/access_device.dart';
import '../../domain/models/auto_unlock_settings.dart';
import '../../domain/models/house_info.dart';
import '../../domain/models/open_result.dart';
import '../../domain/models/qr_pass.dart';
import '../models/api_models.dart';
import '../services/api_client.dart';
import '../services/ble_door_service.dart';
import '../services/local_storage_service.dart';

class AccessDashboardSnapshot {
  final HouseInfo currentHouse;
  final List<HouseInfo> houses;
  final List<AccessDevice> devices;
  final PodConfigDto podConfig;
  final String userMobile;
  final String userDisplayName;

  const AccessDashboardSnapshot({
    required this.currentHouse,
    required this.houses,
    required this.devices,
    required this.podConfig,
    required this.userMobile,
    required this.userDisplayName,
  });
}

typedef DashboardQrRefresh = void Function(
  HouseInfo house,
  PodConfigDto config,
  Future<QrPass> Function() refresh,
);

typedef _HouseRequests = ({
  Future<List<HouseDto>> houses,
  Future<PodConfigDto> podConfig,
  Future<List<EasygoDeviceDto>> easygo,
  Future<List<YdDeviceDto>> yunding,
  Future<List<WrDeviceDto>> wanrui,
});

class AccessRepository {
  final ZhuzherApiClient _apiClient;
  final LocalStorageService _storage;
  final BleDoorService _bleService;

  PodConfigDto _lastPodConfig = const PodConfigDto();
  ({HouseInfo house, String value})? _cachedEncryptInfo;
  int _dashboardRequestId = 0;
  int _qrRequestId = 0;

  AccessRepository({
    required ZhuzherApiClient apiClient,
    required LocalStorageService storage,
    required BleDoorService bleService,
  })  : _apiClient = apiClient,
        _storage = storage,
        _bleService = bleService;

  Stream<List<DiscoveredBlePeripheral>> get discoveredBleStream =>
      _bleService.discoveredPeripheralsStream;

  Stream<bool> get isBleScanningStream => _bleService.isScanningStream;

  bool get isBleScanning => _bleService.isScanning;

  List<DiscoveredBlePeripheral> get discoveredBlePeripherals =>
      _bleService.discoveredPeripherals;

  AutoUnlockSettings getAutoUnlockSettings() =>
      _storage.getAutoUnlockSettings();

  List<String> getQuickDeviceOrder(String projectCode) =>
      _storage.getQuickDeviceOrder(projectCode);

  List<AccessDevice> applyFavoritesFromStorage(
    List<AccessDevice> devices,
    String projectCode,
  ) {
    final favoriteKeys = _storage.getFavoriteDeviceKeys(projectCode);
    return devices
        .map(
          (device) => device.copyWith(
            isFavorite: favoriteKeys.contains(device.uniqueKey),
          ),
        )
        .toList(growable: false);
  }

  Future<void> saveAutoUnlockSettings(AutoUnlockSettings settings) =>
      _storage.saveAutoUnlockSettings(settings);

  Future<void> saveQuickDeviceOrder(
    String projectCode,
    List<String> orderedKeys,
  ) => _storage.saveQuickDeviceOrder(projectCode, orderedKeys);

  Future<void> startBleScan({
    Duration timeout = const Duration(seconds: 6),
    bool clearPrevious = false,
  }) {
    return _bleService.startScan(timeout: timeout, clearPrevious: clearPrevious);
  }

  Future<void> stopBleScan() => _bleService.stopScan();

  void clearCachedState() {
    _dashboardRequestId++;
    _qrRequestId++;
    _lastPodConfig = const PodConfigDto();
    _cachedEncryptInfo = null;
  }

  /// Restores the last fresh access-control snapshot without waiting for the
  /// network, so cached doors can be matched and opened during cold start.
  AccessDashboardSnapshot? getCachedDashboard() {
    final cache = _storage.getCachedAccessMetadata();
    if (cache == null) return null;

    _lastPodConfig = cache.podConfig;
    if (_lastPodConfig.usesNewEncryptInfoQr) {
      final house = cache.currentHouse;
      _cachedEncryptInfo = (
        house: house,
        value: _storage.getCachedQrCode(house.projectCode) ?? '',
      );
    }

    final favoriteKeys = _storage.getFavoriteDeviceKeys(
      cache.currentHouse.projectCode,
    );
    final devices = cache.devices
        .map((device) {
          final withFavorite = device.copyWith(
            isFavorite: favoriteKeys.contains(device.uniqueKey),
          );
          if (!withFavorite.supportsBluetooth) return withFavorite;
          final match = _bleService.findBestMatchForDevice(withFavorite.code);
          return withFavorite.copyWith(matchedBlePeripheral: match);
        })
        .toList(growable: false);

    return AccessDashboardSnapshot(
      currentHouse: cache.currentHouse,
      houses: cache.houses,
      devices: devices,
      podConfig: cache.podConfig,
      userMobile: cache.userMobile,
      userDisplayName: cache.userDisplayName,
    );
  }

  /// Returns cached QR code immediately if available in local storage (§5.8).
  QrPass? getCachedQrPass(String projectCode) {
    final cached = _storage.getCachedQrCode(projectCode);
    if (cached == null || cached.isEmpty) return null;
    final isYmt = cached.startsWith('zze://');
    return QrPass(
      payload: cached,
      mode: isYmt ? QrPassMode.ymtV1 : QrPassMode.encryptInfoV2,
      updatedAt: DateTime.now(),
      isFromCache: true,
    );
  }

  /// §5.1 Loads user house, configuration, and deduplicated access devices.
  Future<AccessDashboardSnapshot> loadDashboard({
    HouseInfo? selectedHouse,
    void Function(HouseInfo house, PodConfigDto config)? onQrContextReady,
    DashboardQrRefresh? onQrRefreshReady,
  }) async {
    final requestId = ++_dashboardRequestId;
    final userId = _storage.getTokenData()?.userId;
    bool isCurrentRequest() =>
        requestId == _dashboardRequestId &&
        userId == _storage.getTokenData()?.userId;

    final cached = _storage.getCachedAccessMetadata();
    var streetCode = _storage.getStreetCode();
    final cachedHouseStreet = cached?.currentHouse.streetCode ?? '';
    if (streetCode.isEmpty && cachedHouseStreet.isNotEmpty) {
      streetCode = cachedHouseStreet;
      unawaited(_ignorePersistenceFailure(_storage.saveStreetCode(streetCode)));
    }
    final cachedHouse = selectedHouse ?? cached?.currentHouse;
    final cachedMobile = cached?.userMobile ?? '';
    final cachedStreet = streetCode;
    final useCachedContext =
        cached != null &&
        cachedHouse != null &&
        cachedHouse.projectCode.isNotEmpty &&
        cachedHouse.houseCode.isNotEmpty &&
        cachedMobile.isNotEmpty &&
        cachedStreet.isNotEmpty;

    final warmUserDetail = useCachedContext
        ? _apiClient.fetchUserDetail()
        : null;
    _HouseRequests? cachedRequests;
    Future<QrPass>? cachedQrRequest;
    if (useCachedContext) {
      cachedRequests = _fetchHouseData(
        cachedHouse,
        cachedHouse.projectCode,
        cachedMobile,
      );
      if (onQrRefreshReady != null &&
          _sameHouse(cachedHouse, cached.currentHouse)) {
        cachedQrRequest = _fetchQrPass(cachedHouse, cached.podConfig);
        // The speculative request can fail before its context is validated.
        cachedQrRequest.ignore();
      }
    }

    if (streetCode.isEmpty) {
      try {
        final fetchedStreet = await _apiClient.fetchMainStreetCode();
        if (isCurrentRequest() &&
            fetchedStreet != null && fetchedStreet.isNotEmpty) {
          streetCode = fetchedStreet;
          await _storage.saveStreetCode(streetCode);
        }
      } catch (_) {}
    }

    if (!isCurrentRequest()) throw StateError('门禁加载已取消');
    final userDetail = await (warmUserDetail ?? _apiClient.fetchUserDetail());
    if (!isCurrentRequest()) throw StateError('门禁加载已取消');
    if (userDetail.mobile.isNotEmpty &&
        userDetail.mobile != _storage.getUserMobile()) {
      unawaited(
        _ignorePersistenceFailure(_storage.saveUserMobile(userDetail.mobile)),
      );
    }
    if (userDetail.bestDisplayName.isNotEmpty &&
        userDetail.bestDisplayName != _storage.getUserNickname()) {
      unawaited(
        _ignorePersistenceFailure(
          _storage.saveUserNickname(userDetail.bestDisplayName),
        ),
      );
    }
    if (userDetail.mainStreetCode.isNotEmpty) {
      streetCode = userDetail.mainStreetCode;
      if (streetCode != _storage.getStreetCode()) {
        // The following authenticated requests read this header from storage.
        await _storage.saveStreetCode(streetCode);
      }
    }

    if (!isCurrentRequest()) throw StateError('门禁加载已取消');
    final mainHouse = userDetail.toMainHouse(fallbackStreetCode: streetCode) ??
        const HouseInfo(
          houseCode: '',
          houseName: '默认房屋',
          buildingCode: '',
          buildingName: '',
          projectCode: '',
          projectName: '当前社区',
        );

    // Keep a previously selected secondary house while the server's main
    // house is unchanged. Older cache entries only contain the active house.
    final cachedMainHouse = cached?.mainHouse;
    final activeSelection =
        selectedHouse ??
        (cachedMainHouse != null &&
                _sameHouse(cachedMainHouse, mainHouse) &&
                !_sameHouse(cached!.currentHouse, cachedMainHouse)
            ? cached.currentHouse
            : null);
    final requestHouse = activeSelection ?? mainHouse;
    final projectCode = requestHouse.projectCode.isNotEmpty
        ? requestHouse.projectCode
        : mainHouse.projectCode;

    if (projectCode.isNotEmpty && projectCode != _storage.getProjectCode()) {
      unawaited(
        _ignorePersistenceFailure(_storage.saveProjectCode(projectCode)),
      );
    }

    final savedMobile = _storage.getUserMobile();
    final userMobile = userDetail.mobile.isNotEmpty
        ? userDetail.mobile
        : savedMobile.isNotEmpty
        ? savedMobile
        : cachedMobile;
    final cachedContextMatches =
        cachedRequests != null &&
        _sameHouse(cachedHouse!, requestHouse) &&
        cachedStreet == streetCode &&
        cachedMobile == userMobile;
    final requests = cachedContextMatches
        ? cachedRequests
        : _fetchHouseData(requestHouse, projectCode, userMobile);

    void provideQrContext(HouseInfo house, PodConfigDto config) {
      if (!isCurrentRequest()) return;
      onQrContextReady?.call(house, config);
      final reuseQr =
          cachedContextMatches &&
          cachedQrRequest != null &&
          _sameHouse(cachedHouse, house) &&
          cached!.podConfig.usesNewEncryptInfoQr == config.usesNewEncryptInfoQr;
      onQrRefreshReady?.call(
        house,
        config,
        () {
          if (!isCurrentRequest()) throw StateError('二维码刷新已取消');
          return reuseQr
              ? _refreshQrPass(house, config, prefetchedPass: cachedQrRequest)
              : refreshQrPass(house: house, podConfig: config);
        },
      );
    }

    final podConfig = await requests.podConfig;
    if (activeSelection != null) provideQrContext(activeSelection, podConfig);
    final houseDtos = await requests.houses;
    final houses = houseDtos.isEmpty
        ? <HouseInfo>[mainHouse]
        : houseDtos.map((h) => h.toDomain(streetCode: streetCode)).toList();
    final activeHouse =
        activeSelection ??
        houses.firstWhere(
          (h) => h.houseCode == mainHouse.houseCode,
          orElse: () => houses.first,
        );

    if (activeSelection == null) provideQrContext(activeHouse, podConfig);
    final (easygoDtos, yundingDtos, wrDtos) = await (
      requests.easygo,
      requests.yunding,
      requests.wanrui,
    ).wait;
    if (!isCurrentRequest()) throw StateError('门禁加载已取消');
    _lastPodConfig = podConfig;

    final favoriteKeys = _storage.getFavoriteDeviceKeys(activeHouse.projectCode);
    final deduplicatedMap = <String, AccessDevice>{};

    for (final dto in easygoDtos) {
      final device = dto.toDomain(
        currentHouse: activeHouse,
        isFavorite: false,
      );
      if (device.code.isEmpty && device.id.isEmpty) continue;
      final matchedBle = _bleService.findBestMatchForDevice(device.code);
      deduplicatedMap.putIfAbsent(
        device.uniqueKey,
        () => device.copyWith(
          isFavorite: favoriteKeys.contains(device.uniqueKey),
          matchedBlePeripheral: matchedBle,
        ),
      );
    }

    for (final dto in wrDtos) {
      final device = dto.toDomain(
        currentHouse: activeHouse,
        isFavorite: false,
      );
      if (device.code.isEmpty) continue;
      final matchedBle = _bleService.findBestMatchForDevice(device.code);
      deduplicatedMap.putIfAbsent(
        device.uniqueKey,
        () => device.copyWith(
          isFavorite: favoriteKeys.contains(device.uniqueKey),
          matchedBlePeripheral: matchedBle,
        ),
      );
    }

    for (final dto in yundingDtos) {
      final device = dto.toDomain(
        currentHouse: activeHouse,
        isFavorite: false,
      );
      if (device.code.isEmpty) continue;
      deduplicatedMap.putIfAbsent(
        device.uniqueKey,
        () => device.copyWith(
          isFavorite: favoriteKeys.contains(device.uniqueKey),
        ),
      );
    }

    final snapshot = AccessDashboardSnapshot(
      currentHouse: activeHouse,
      houses: houses,
      devices: deduplicatedMap.values.toList(),
      podConfig: _lastPodConfig,
      userMobile: userMobile,
      userDisplayName: userDetail.bestDisplayName,
    );

    unawaited(
      _ignorePersistenceFailure(
        _storage.saveAccessMetadata(
          currentHouse: snapshot.currentHouse,
          mainHouse: mainHouse,
          houses: snapshot.houses,
          devices: snapshot.devices,
          podConfig: snapshot.podConfig,
          userMobile: snapshot.userMobile,
          userDisplayName: snapshot.userDisplayName,
        ),
      ),
    );

    return snapshot;
  }

  bool _sameHouse(HouseInfo a, HouseInfo b) =>
      a.houseCode == b.houseCode &&
      a.projectCode == b.projectCode &&
      a.buildingCode == b.buildingCode;

  _HouseRequests _fetchHouseData(
    HouseInfo house,
    String projectCode,
    String mobile,
  ) {
    final hasHouse = house.projectCode.isNotEmpty && house.houseCode.isNotEmpty;
    return (
      houses: projectCode.isNotEmpty
          ? _apiClient
                .fetchProjectHouses(projectCode)
                .catchError((_) => const <HouseDto>[])
          : Future.value(const <HouseDto>[]),
      podConfig: _apiClient
          .fetchPodConfig(projectCode: house.projectCode)
          .catchError((_) => const PodConfigDto()),
      easygo: hasHouse
          ? _apiClient
                .fetchEasygoDevices(
                  buildingCode: house.buildingCode,
                  houseCode: house.houseCode,
                  projectCode: house.projectCode,
                )
                .catchError((_) => const <EasygoDeviceDto>[])
          : Future.value(const <EasygoDeviceDto>[]),
      yunding: _apiClient
          .fetchYundingDevices(projectCode: house.projectCode)
          .catchError((_) => const <YdDeviceDto>[]),
      wanrui: hasHouse && mobile.isNotEmpty
          ? _apiClient
                .fetchAcsAuthList(
                  propertyCode: house.houseCode,
                  projectCode: house.projectCode,
                  userName: mobile,
                )
                .catchError((_) => const <WrDeviceDto>[])
          : Future.value(const <WrDeviceDto>[]),
    );
  }

  Future<void> _ignorePersistenceFailure(Future<void> operation) async {
    try {
      await operation;
    } catch (_) {
      // Persistence is best-effort and never delays fresh network data.
    }
  }

  /// §5.8 Fetches fresh QR pass according to `podConfig.modes` and updates cache.
  Future<QrPass> refreshQrPass({
    required HouseInfo house,
    PodConfigDto? podConfig,
  }) => _refreshQrPass(house, podConfig ?? _lastPodConfig);

  Future<QrPass> _refreshQrPass(
    HouseInfo house,
    PodConfigDto config, {
    Future<QrPass>? prefetchedPass,
  }) async {
    final requestId = ++_qrRequestId;
    final userId = _storage.getTokenData()?.userId;
    final pass = await (prefetchedPass ?? _fetchQrPass(house, config));
    if (requestId == _qrRequestId &&
        userId == _storage.getTokenData()?.userId) {
      if (pass.mode == QrPassMode.encryptInfoV2) {
        _cachedEncryptInfo = (house: house, value: pass.payload);
      }
      if (pass.payload.isNotEmpty && house.projectCode.isNotEmpty) {
        await _storage.saveCachedQrCode(house.projectCode, pass.payload);
      }
    }
    return pass;
  }

  Future<QrPass> _fetchQrPass(HouseInfo house, PodConfigDto config) async {
    if (config.usesNewEncryptInfoQr &&
        house.projectCode.isNotEmpty &&
        house.houseCode.isNotEmpty) {
      final openInfo = await _apiClient.fetchGenerateInfo(
        projectCode: house.projectCode,
        houseCode: house.houseCode,
      );
      return QrPass(
        payload: openInfo.computeEncryptInfo(),
        mode: QrPassMode.encryptInfoV2,
        updatedAt: DateTime.now(),
      );
    }

    final ymt = await _apiClient.fetchYmtQrCode(projectCode: house.projectCode);
    final expiresAt = ymt.passcodeExpireTime > 0
        ? DateTime.fromMillisecondsSinceEpoch(ymt.passcodeExpireTime * 1000)
        : DateTime.now().add(const Duration(hours: 1));
    return QrPass(
      payload: ymt.openDoorCode,
      mode: QrPassMode.ymtV1,
      expiresAt: expiresAt,
      updatedAt: DateTime.now(),
    );
  }

  /// Toggles favorite status for a device and persists to local storage.
  Future<Set<String>> toggleFavoriteDevice({
    required String projectCode,
    required String uniqueKey,
  }) async {
    final favorites = _storage.getFavoriteDeviceKeys(projectCode);
    if (favorites.contains(uniqueKey)) {
      favorites.remove(uniqueKey);
    } else {
      favorites.add(uniqueKey);
    }
    await _storage.saveFavoriteDeviceKeys(projectCode, favorites);
    return favorites;
  }

  /// Re-evaluates BLE peripheral matches for a list of devices.
  List<AccessDevice> attachBleMatches(List<AccessDevice> devices) {
    return devices.map((device) {
      if (!device.supportsBluetooth) return device;
      final match = _bleService.findBestMatchForDevice(device.code);
      if (match == null) {
        return device.copyWith(clearBlePeripheral: true);
      }
      return device.copyWith(matchedBlePeripheral: match);
    }).toList();
  }

  /// §4.2 Opens a door device using the optimal channel (Remote, BLE, or Dual-Channel Race).
  Future<OpenDoorResult> openDoor({
    required AccessDevice device,
    required HouseInfo house,
    OpenChannel? preferredChannel,
  }) async {
    final userMobile = _storage.getUserMobile();

    switch (device.vendor) {
      case DeviceVendorType.yunding:
        try {
          await _apiClient.openYundingRemote(device.code);
          return const OpenDoorResult(
            isSuccess: true,
            channel: OpenChannel.remote,
            message: '云丁远程开门成功',
          );
        } catch (e) {
          return OpenDoorResult(
            isSuccess: false,
            channel: OpenChannel.remote,
            message: '云丁开门失败：$e',
            errorCode: 40006,
          );
        }

      case DeviceVendorType.easygo:
        if (preferredChannel == OpenChannel.remote ||
            (device.supportsRemote && !device.supportsBluetooth)) {
          return _openEasygoRemote(device);
        }
        if (preferredChannel == OpenChannel.bluetooth ||
            (device.supportsBluetooth && !device.supportsRemote)) {
          return _openEasygoBle(device: device, house: house, account: userMobile);
        }
        if (device.supportsRemote && device.supportsBluetooth) {
          // §4.2 Dual-channel concurrent race: first success wins; fallback if one fails
          return _raceChannels(
            remoteFuture: _openEasygoRemote(device),
            bleFuture: _openEasygoBle(
              device: device,
              house: house,
              account: userMobile,
            ),
          );
        }
        return const OpenDoorResult(
          isSuccess: false,
          channel: OpenChannel.remote,
          message: '配置异常，网络蓝牙双通道已关闭',
          errorCode: 40004,
        );

      case DeviceVendorType.wanrui:
        final openType = device.wrOpenType ?? '3';
        final broadcastAll = openType == '4';
        if (preferredChannel == OpenChannel.bluetooth ||
            openType == '1' ||
            openType == '4') {
          return _openWanruiBle(
            device: device,
            house: house,
            account: userMobile,
            broadcastAll: broadcastAll,
          );
        }
        if (preferredChannel == OpenChannel.remote || openType == '2') {
          return _openWanruiRemote(
            device: device,
            house: house,
            userName: userMobile,
          );
        }
        return _raceChannels(
          remoteFuture: _openWanruiRemote(
            device: device,
            house: house,
            userName: userMobile,
          ),
          bleFuture: _openWanruiBle(
            device: device,
            house: house,
            account: userMobile,
            broadcastAll: false,
          ),
        );
    }
  }

  /// Opens one channel at a time and falls back to the other supported channel.
  /// This deterministic order is used by auto-unlock; manual opening keeps the
  /// faster dual-channel race above.
  Future<OpenDoorResult> openDoorWithPriority({
    required AccessDevice device,
    required HouseInfo house,
    required AutoUnlockPriority priority,
  }) async {
    final preferred = priority == AutoUnlockPriority.remoteFirst
        ? OpenChannel.remote
        : OpenChannel.bluetooth;
    final fallback = priority == AutoUnlockPriority.remoteFirst
        ? OpenChannel.bluetooth
        : OpenChannel.remote;
    final supported = <OpenChannel>[
      if (device.supportsRemote) OpenChannel.remote,
      if (device.supportsBluetooth) OpenChannel.bluetooth,
    ];

    if (supported.isEmpty) {
      return const OpenDoorResult(
        isSuccess: false,
        channel: OpenChannel.remote,
        message: '该门禁没有可用的网络或蓝牙开门方式',
        errorCode: 40004,
      );
    }

    final firstChannel = supported.contains(preferred) ? preferred : fallback;
    final firstResult = await openDoor(
      device: device,
      house: house,
      preferredChannel: firstChannel,
    );
    if (firstResult.isSuccess || supported.length == 1) return firstResult;

    final secondChannel = firstChannel == preferred ? fallback : preferred;
    final secondResult = await openDoor(
      device: device,
      house: house,
      preferredChannel: secondChannel,
    );
    if (secondResult.isSuccess) return secondResult;

    return OpenDoorResult(
      isSuccess: false,
      channel: OpenChannel.dualRace,
      message: '${firstResult.message}；${secondResult.message}',
      errorCode: secondResult.errorCode ?? firstResult.errorCode,
    );
  }

  Future<OpenDoorResult> _openEasygoRemote(AccessDevice device) async {
    try {
      await _apiClient.openEasygoRemote(device.code);
      return OpenDoorResult(
        isSuccess: true,
        channel: OpenChannel.remote,
        message: '「${device.name}」远程开门成功',
      );
    } catch (e) {
      return OpenDoorResult(
        isSuccess: false,
        channel: OpenChannel.remote,
        message: '远程开门失败：$e',
        errorCode: 40005,
      );
    }
  }

  Future<OpenDoorResult> _openEasygoBle({
    required AccessDevice device,
    required HouseInfo house,
    required String account,
  }) async {
    try {
      final cached = _cachedEncryptInfo;
      var encryptInfo =
          cached != null &&
              cached.house.projectCode == house.projectCode &&
              cached.house.houseCode == house.houseCode
          ? cached.value
          : '';
      if (encryptInfo.isEmpty &&
          house.projectCode.isNotEmpty &&
          house.houseCode.isNotEmpty) {
        try {
          final requestId = _qrRequestId;
          final userId = _storage.getTokenData()?.userId;
          final info = await _apiClient.fetchGenerateInfo(
            projectCode: house.projectCode,
            houseCode: house.houseCode,
          );
          encryptInfo = info.computeEncryptInfo();
          if (requestId == _qrRequestId &&
              userId == _storage.getTokenData()?.userId) {
            _cachedEncryptInfo = (house: house, value: encryptInfo);
          }
        } catch (_) {}
      }

      final msg = await _bleService.openDoorByBle(
        devId: device.code,
        projectCode: device.projectCode ?? house.projectCode,
        buildingCode: device.buildingCode ?? house.buildingCode,
        propertyCode: device.houseCode ?? house.houseCode,
        account: account,
        encryptInfo: encryptInfo,
      );
      return OpenDoorResult(
        isSuccess: true,
        channel: OpenChannel.bluetooth,
        message: '「${device.name}」$msg',
      );
    } catch (e) {
      return OpenDoorResult(
        isSuccess: false,
        channel: OpenChannel.bluetooth,
        message: '$e',
        errorCode: e is BleException ? e.code : 30004,
      );
    }
  }

  Future<OpenDoorResult> _openWanruiRemote({
    required AccessDevice device,
    required HouseInfo house,
    required String userName,
  }) async {
    try {
      await _apiClient.openWanruiRemote(
        userName: userName,
        devId: device.code,
        buildingCode: device.buildingCode ?? house.buildingCode,
        propertyCode: device.houseCode ?? house.houseCode,
        projectCode: device.projectCode ?? house.projectCode,
      );
      return OpenDoorResult(
        isSuccess: true,
        channel: OpenChannel.remote,
        message: '「${device.name}」万睿远程开门成功',
      );
    } catch (e) {
      return OpenDoorResult(
        isSuccess: false,
        channel: OpenChannel.remote,
        message: '万睿远程开门异常：$e',
        errorCode: 40003,
      );
    }
  }

  Future<OpenDoorResult> _openWanruiBle({
    required AccessDevice device,
    required HouseInfo house,
    required String account,
    required bool broadcastAll,
  }) async {
    try {
      final msg = await _bleService.openDoorByBle(
        devId: device.code,
        projectCode: device.projectCode ?? house.projectCode,
        buildingCode: device.buildingCode ?? house.buildingCode,
        propertyCode: device.houseCode ?? house.houseCode,
        account: account,
        devicePwd: device.wrDevPwd,
        broadcastOpenAll: broadcastAll,
      );
      return OpenDoorResult(
        isSuccess: true,
        channel: OpenChannel.bluetooth,
        message: '「${device.name}」$msg',
      );
    } catch (e) {
      return OpenDoorResult(
        isSuccess: false,
        channel: OpenChannel.bluetooth,
        message: '$e',
        errorCode: e is BleException ? e.code : 30004,
      );
    }
  }

  /// §4.2 Concurrent race between Remote and BLE: first success wins; waits for second if first fails.
  Future<OpenDoorResult> _raceChannels({
    required Future<OpenDoorResult> remoteFuture,
    required Future<OpenDoorResult> bleFuture,
  }) async {
    final completer = Completer<OpenDoorResult>();
    OpenDoorResult? firstFailure;

    void handleResult(OpenDoorResult result) {
      if (completer.isCompleted) return;
      if (result.isSuccess) {
        completer.complete(result);
      } else if (firstFailure == null) {
        firstFailure = result;
      } else {
        completer.complete(
          OpenDoorResult(
            isSuccess: false,
            channel: OpenChannel.dualRace,
            message: '${firstFailure!.message}；${result.message}',
            errorCode: 40007,
          ),
        );
      }
    }

    unawaited(remoteFuture.then(handleResult));
    unawaited(bleFuture.then(handleResult));

    return completer.future;
  }
}
