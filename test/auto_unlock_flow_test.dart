import 'dart:async';

import 'package:flutter_app/data/models/api_models.dart';
import 'package:flutter_app/data/repositories/access_repository.dart';
import 'package:flutter_app/data/repositories/auth_repository.dart';
import 'package:flutter_app/data/services/api_client.dart';
import 'package:flutter_app/data/services/ble_door_service.dart';
import 'package:flutter_app/data/services/device_info_service.dart';
import 'package:flutter_app/data/services/local_storage_service.dart';
import 'package:flutter_app/data/services/location_service.dart';
import 'package:flutter_app/domain/models/access_device.dart';
import 'package:flutter_app/domain/models/auto_unlock_settings.dart';
import 'package:flutter_app/domain/models/house_info.dart';
import 'package:flutter_app/domain/models/open_result.dart';
import 'package:flutter_app/domain/models/qr_pass.dart';
import 'package:flutter_app/ui/core/theme/expressive_theme.dart';
import 'package:flutter_app/ui/features/home/view_models/home_view_model.dart';
import 'package:flutter_app/ui/features/home/views/home_screen.dart';
import 'package:flutter_app/ui/features/home/views/widgets/device_tile.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const house = HouseInfo(
    houseCode: 'HOUSE-1',
    houseName: '1 栋 101',
    buildingCode: 'BUILDING-1',
    buildingName: '1 栋',
    projectCode: 'PROJECT-1',
    projectName: '测试社区',
  );
  const northDoor = AccessDevice(
    uniqueKey: 'easygo:NORTH',
    id: 'NORTH',
    code: 'NORTH',
    name: '北门',
    vendor: DeviceVendorType.easygo,
    supportsBluetooth: true,
    supportsRemote: true,
  );
  const southDoor = AccessDevice(
    uniqueKey: 'easygo:SOUTH',
    id: 'SOUTH',
    code: 'SOUTH',
    name: '南门',
    vendor: DeviceVendorType.easygo,
    supportsBluetooth: true,
    supportsRemote: true,
  );

  Future<
    ({
      LocalStorageService storage,
      ZhuzherApiClient apiClient,
      AuthRepository authRepository,
    })
  >
  createDependencies() async {
    SharedPreferences.setMockInitialValues({});
    final storage = await LocalStorageService.create();
    await storage.saveTokenData(
      const TokenDataDto(
        accessToken: 'access-token',
        refreshToken: 'refresh-token',
        expires: 2000000000,
        expiresIn: 3600,
        userId: 'USER-1',
      ),
    );
    final apiClient = ZhuzherApiClient(
      storage: storage,
      deviceInfo: const DeviceInfo(model: 'Test', osVersion: '1'),
    );
    return (
      storage: storage,
      apiClient: apiClient,
      authRepository: AuthRepository(apiClient: apiClient, storage: storage),
    );
  }

  test(
    'launch locates once and auto-opens the nearest recorded door',
    () async {
      final dependencies = await createDependencies();
      final now = DateTime.utc(2026, 10, 13);
      final settings = AutoUnlockSettings(
        enabled: true,
        radiusMeters: 20,
        priority: AutoUnlockPriority.bluetoothFirst,
        doorLocations: {
          northDoor.uniqueKey: DoorLocation(
            deviceKey: northDoor.uniqueKey,
            deviceName: northDoor.name,
            latitude: 25.00009,
            longitude: 121,
            accuracyMeters: 5,
            savedAt: now,
          ),
          southDoor.uniqueKey: DoorLocation(
            deviceKey: southDoor.uniqueKey,
            deviceName: southDoor.name,
            latitude: 25.00004,
            longitude: 121,
            accuracyMeters: 5,
            savedAt: now,
          ),
        },
      );
      final dashboard = Completer<void>();
      final repository = _FakeAccessRepository(
        apiClient: dependencies.apiClient,
        storage: dependencies.storage,
        settings: settings,
        dashboardReady: dashboard.future,
        snapshot: const AccessDashboardSnapshot(
          currentHouse: house,
          houses: [house],
          devices: [northDoor, southDoor],
          podConfig: PodConfigDto(),
          userMobile: '13800138000',
          userDisplayName: '测试用户',
        ),
      );
      final location = _FakeLocationProvider(const [
        DeviceLocation(latitude: 25, longitude: 121, accuracyMeters: 4),
      ]);
      final viewModel = HomeViewModel(
        accessRepository: repository,
        authRepository: dependencies.authRepository,
        locationProvider: location,
      );
      addTearDown(viewModel.dispose);

      final result = await viewModel.initialize();

      expect(location.readCount, 1);
      expect(repository.openedDevice, southDoor);
      expect(repository.openedPriority, AutoUnlockPriority.bluetoothFirst);
      expect(result?.isSuccess, isTrue);
      expect(result?.message, contains('自动解锁'));
      expect(viewModel.isLoadingDashboard, isTrue);
      dashboard.complete();
    },
  );

  testWidgets('uncached launch displays the QR while doors are loading', (
    tester,
  ) async {
    final dependencies = await createDependencies();
    final repository = _PendingAccessRepository(
      apiClient: dependencies.apiClient,
      storage: dependencies.storage,
      snapshot: const AccessDashboardSnapshot(
        currentHouse: house,
        houses: [house],
        devices: [northDoor],
        podConfig: PodConfigDto(),
        userMobile: '13800138000',
        userDisplayName: '测试用户',
      ),
    );
    final viewModel = HomeViewModel(
      accessRepository: repository,
      authRepository: dependencies.authRepository,
      locationProvider: _FakeLocationProvider(const []),
    );
    addTearDown(viewModel.dispose);

    await tester.pumpWidget(
      M3EMaterialApp(
        data: ExpressiveTheme.lightData(),
        autoTheming: false,
        dynamicColoring: false,
        home: HomeScreen(viewModel: viewModel, onLoggedOut: () {}),
      ),
    );
    await tester.pump();

    expect(
      find.byKey(const ValueKey('dashboard-sync-placeholder')),
      findsOneWidget,
    );
    expect(find.byType(M3ELoadingIndicator), findsNothing);
    expect(find.byIcon(M3EIcons.settings_rounded), findsOneWidget);

    repository.provideQrContext();
    await tester.pumpAndSettle();
    expect(find.byType(QrImageView), findsOneWidget);
    expect(
      find.byKey(const ValueKey('dashboard-sync-placeholder')),
      findsOneWidget,
    );

    repository.complete();
    await tester.pumpAndSettle();
    expect(find.text('北门'), findsWidgets);
  });

  testWidgets('saved location icon exposes its deletion action', (
    tester,
  ) async {
    var deletionRequested = false;

    await tester.pumpWidget(
      M3EMaterialApp(
        data: ExpressiveTheme.lightData(),
        autoTheming: false,
        dynamicColoring: false,
        home: Scaffold(
          body: DeviceTile(
            device: northDoor,
            isOpening: false,
            hasSavedLocation: true,
            onDeleteLocation: () => deletionRequested = true,
          ),
        ),
      ),
    );

    final locationButton = find.byKey(
      const ValueKey('saved-location-easygo:NORTH'),
    );
    expect(locationButton, findsOneWidget);
    await tester.tap(locationButton);

    expect(deletionRequested, isTrue);
  });

  test('priority opening falls back to the second supported channel', () async {
    final dependencies = await createDependencies();
    final repository = _PriorityAccessRepository(
      apiClient: dependencies.apiClient,
      storage: dependencies.storage,
      results: const [
        OpenDoorResult(
          isSuccess: false,
          channel: OpenChannel.remote,
          message: '网络失败',
        ),
        OpenDoorResult(
          isSuccess: true,
          channel: OpenChannel.bluetooth,
          message: '蓝牙成功',
        ),
      ],
    );

    final result = await repository.openDoorWithPriority(
      device: northDoor,
      house: house,
      priority: AutoUnlockPriority.remoteFirst,
    );

    expect(repository.attemptedChannels, [
      OpenChannel.remote,
      OpenChannel.bluetooth,
    ]);
    expect(result.isSuccess, isTrue);
    expect(result.channel, OpenChannel.bluetooth);
  });

  test(
    'first manual open saves a location and a large offset asks to update',
    () async {
      final dependencies = await createDependencies();
      final repository = _FakeAccessRepository(
        apiClient: dependencies.apiClient,
        storage: dependencies.storage,
        settings: const AutoUnlockSettings(enabled: true, radiusMeters: 10),
        snapshot: const AccessDashboardSnapshot(
          currentHouse: house,
          houses: [house],
          devices: [northDoor],
          podConfig: PodConfigDto(),
          userMobile: '13800138000',
          userDisplayName: '测试用户',
        ),
      );
      final location = _FakeLocationProvider(const [
        DeviceLocation(latitude: 25, longitude: 121, accuracyMeters: 4),
        DeviceLocation(latitude: 25.001, longitude: 121, accuracyMeters: 4),
      ]);
      final viewModel = HomeViewModel(
        accessRepository: repository,
        authRepository: dependencies.authRepository,
        locationProvider: location,
      );
      addTearDown(viewModel.dispose);

      final first = await viewModel.captureDoorLocation(northDoor);
      final second = await viewModel.captureDoorLocation(northDoor);

      expect(first?.status, DoorLocationCaptureStatus.saved);
      expect(second?.status, DoorLocationCaptureStatus.correctionSuggested);
      expect(second?.distanceMeters, greaterThan(100));
    },
  );

  test(
    'disabled door neither auto-opens nor records a location after manual open',
    () async {
      final dependencies = await createDependencies();
      final settings = AutoUnlockSettings(
        enabled: true,
        radiusMeters: 20,
        disabledDoorLocationKeys: {northDoor.uniqueKey},
        doorLocations: {
          northDoor.uniqueKey: DoorLocation(
            deviceKey: northDoor.uniqueKey,
            deviceName: northDoor.name,
            latitude: 25,
            longitude: 121,
            accuracyMeters: 5,
            savedAt: DateTime.utc(2026, 10, 13),
          ),
        },
      );
      final repository = _FakeAccessRepository(
        apiClient: dependencies.apiClient,
        storage: dependencies.storage,
        settings: settings,
        snapshot: const AccessDashboardSnapshot(
          currentHouse: house,
          houses: [house],
          devices: [northDoor],
          podConfig: PodConfigDto(),
          userMobile: '13800138000',
          userDisplayName: '测试用户',
        ),
      );
      final location = _FakeLocationProvider(const [
        DeviceLocation(latitude: 25, longitude: 121, accuracyMeters: 4),
      ]);
      final viewModel = HomeViewModel(
        accessRepository: repository,
        authRepository: dependencies.authRepository,
        locationProvider: location,
      );
      addTearDown(viewModel.dispose);

      final launchResult = await viewModel.initialize();
      final captureResult = await viewModel.captureDoorLocation(northDoor);

      expect(launchResult, isNull);
      expect(repository.openedDevice, isNull);
      expect(captureResult, isNull);
      expect(location.readCount, 1);
      expect(viewModel.hasSavedDoorLocation(northDoor.uniqueKey), isTrue);
    },
  );

  test('isDoorLocationNearby returns true only within configured radius', () async {
    final dependencies = await createDependencies();
    final repository = _FakeAccessRepository(
      apiClient: dependencies.apiClient,
      storage: dependencies.storage,
      settings: AutoUnlockSettings(
        enabled: true,
        radiusMeters: 20,
        doorLocations: {
          northDoor.uniqueKey: DoorLocation(
            deviceKey: northDoor.uniqueKey,
            deviceName: northDoor.name,
            latitude: 25.00000,
            longitude: 121.00000,
            accuracyMeters: 5,
            savedAt: DateTime.now(),
          ),
        },
      ),
      snapshot: const AccessDashboardSnapshot(
        currentHouse: house,
        houses: [house],
        devices: [northDoor],
        podConfig: PodConfigDto(),
        userMobile: '13800138000',
        userDisplayName: '测试用户',
      ),
    );
    final viewModel = HomeViewModel(
      accessRepository: repository,
      authRepository: dependencies.authRepository,
      locationProvider: _FakeLocationProvider(const []),
    );
    addTearDown(viewModel.dispose);

    // No current location yet -> false
    expect(viewModel.isDoorLocationNearby(northDoor.uniqueKey), isFalse);

    // Unsaved device key -> false
    viewModel.setCurrentDeviceLocationForTest(
      const DeviceLocation(latitude: 25.00000, longitude: 121.00000, accuracyMeters: 5),
    );
    expect(viewModel.isDoorLocationNearby('unsaved-key'), isFalse);

    // Nearby location (distance ~ 0m <= 20m) -> true
    expect(viewModel.isDoorLocationNearby(northDoor.uniqueKey), isTrue);

    // Far away location (latitude 25.01 is > 1km away) -> false
    viewModel.setCurrentDeviceLocationForTest(
      const DeviceLocation(latitude: 25.01000, longitude: 121.00000, accuracyMeters: 5),
    );
    expect(viewModel.isDoorLocationNearby(northDoor.uniqueKey), isFalse);
  });
}

class _FakeLocationProvider implements LocationProvider {
  final List<DeviceLocation> locations;
  int readCount = 0;

  _FakeLocationProvider(this.locations);

  @override
  Future<void> ensurePermission() async {}

  @override
  Future<DeviceLocation> getCurrentLocation() async {
    final index = readCount < locations.length
        ? readCount
        : locations.length - 1;
    final location = locations[index];
    readCount += 1;
    return location;
  }
}

class _FakeAccessRepository extends AccessRepository {
  final AutoUnlockSettings settings;
  final AccessDashboardSnapshot snapshot;
  final Future<void>? dashboardReady;
  AccessDevice? openedDevice;
  AutoUnlockPriority? openedPriority;

  _FakeAccessRepository({
    required super.apiClient,
    required super.storage,
    required this.settings,
    required this.snapshot,
    this.dashboardReady,
  }) : super(bleService: BleDoorService());

  @override
  Stream<List<DiscoveredBlePeripheral>> get discoveredBleStream =>
      const Stream.empty();

  @override
  Stream<bool> get isBleScanningStream => const Stream.empty();

  @override
  AutoUnlockSettings getAutoUnlockSettings() => settings;

  @override
  AccessDashboardSnapshot? getCachedDashboard() => snapshot;

  @override
  Future<AccessDashboardSnapshot> loadDashboard({
    HouseInfo? selectedHouse,
    void Function(HouseInfo house, PodConfigDto config)? onQrContextReady,
    DashboardQrRefresh? onQrRefreshReady,
  }) async {
    await dashboardReady;
    onQrContextReady?.call(snapshot.currentHouse, snapshot.podConfig);
    provideDashboardQr(onQrRefreshReady);
    return snapshot;
  }

  void provideDashboardQr(DashboardQrRefresh? onQrRefreshReady) {
    final house = snapshot.currentHouse;
    final config = snapshot.podConfig;
    onQrRefreshReady?.call(
      house,
      config,
      () => refreshQrPass(house: house, podConfig: config),
    );
  }

  @override
  Future<void> startBleScan({
    Duration timeout = const Duration(seconds: 6),
    bool clearPrevious = false,
  }) async {}

  @override
  List<AccessDevice> attachBleMatches(List<AccessDevice> devices) => devices;

  @override
  QrPass? getCachedQrPass(String projectCode) => null;

  @override
  Future<QrPass> refreshQrPass({
    required HouseInfo house,
    PodConfigDto? podConfig,
  }) async => QrPass(
    payload: 'test',
    mode: QrPassMode.encryptInfoV2,
    updatedAt: DateTime.now(),
  );

  @override
  Future<OpenDoorResult> openDoorWithPriority({
    required AccessDevice device,
    required HouseInfo house,
    required AutoUnlockPriority priority,
  }) async {
    openedDevice = device;
    openedPriority = priority;
    return const OpenDoorResult(
      isSuccess: true,
      channel: OpenChannel.bluetooth,
      message: '蓝牙开门成功',
    );
  }
}

class _PendingAccessRepository extends _FakeAccessRepository {
  final Completer<AccessDashboardSnapshot> _dashboard = Completer();
  void Function(HouseInfo, PodConfigDto)? _onQrContextReady;
  DashboardQrRefresh? _onQrRefreshReady;

  _PendingAccessRepository({
    required super.apiClient,
    required super.storage,
    required super.snapshot,
  }) : super(settings: const AutoUnlockSettings());

  @override
  AccessDashboardSnapshot? getCachedDashboard() => null;

  @override
  Future<AccessDashboardSnapshot> loadDashboard({
    HouseInfo? selectedHouse,
    void Function(HouseInfo house, PodConfigDto config)? onQrContextReady,
    DashboardQrRefresh? onQrRefreshReady,
  }) {
    _onQrContextReady = onQrContextReady;
    _onQrRefreshReady = onQrRefreshReady;
    return _dashboard.future;
  }

  void provideQrContext() {
    _onQrContextReady?.call(snapshot.currentHouse, snapshot.podConfig);
    provideDashboardQr(_onQrRefreshReady);
  }

  void complete() => _dashboard.complete(snapshot);
}

class _PriorityAccessRepository extends AccessRepository {
  final List<OpenDoorResult> results;
  final List<OpenChannel> attemptedChannels = [];

  _PriorityAccessRepository({
    required super.apiClient,
    required super.storage,
    required this.results,
  }) : super(bleService: BleDoorService());

  @override
  Future<OpenDoorResult> openDoor({
    required AccessDevice device,
    required HouseInfo house,
    OpenChannel? preferredChannel,
  }) async {
    attemptedChannels.add(preferredChannel!);
    return results[attemptedChannels.length - 1];
  }
}
