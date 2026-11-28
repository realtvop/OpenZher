import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_app/data/crypto/zhuzher_crypto.dart';
import 'package:flutter_app/data/models/api_models.dart';
import 'package:flutter_app/data/repositories/access_repository.dart';
import 'package:flutter_app/data/repositories/auth_repository.dart';
import 'package:flutter_app/data/services/api_client.dart';
import 'package:flutter_app/data/services/ble_door_service.dart';
import 'package:flutter_app/data/services/device_info_service.dart';
import 'package:flutter_app/data/services/local_storage_service.dart';
import 'package:flutter_app/domain/models/access_device.dart';
import 'package:flutter_app/domain/models/auto_unlock_settings.dart';
import 'package:flutter_app/domain/models/cloud_sync.dart';
import 'package:flutter_app/domain/models/house_info.dart';
import 'package:flutter_app/domain/models/user_session.dart';
import 'package:flutter_app/main.dart';
import 'package:flutter_app/ui/core/theme/expressive_theme.dart';
import 'package:flutter_app/ui/features/auth/view_models/login_view_model.dart';
import 'package:flutter_app/ui/features/auth/views/login_screen.dart';
import 'package:flutter_app/ui/features/home/views/home_screen.dart';
import 'package:flutter_app/ui/features/home/views/widgets/device_tile.dart';
import 'package:flutter_app/ui/features/home/views/widgets/qr_pass_card.dart';
import 'package:flutter_app/ui/features/home/views/widgets/quick_device_list.dart';
import 'package:flutter_app/ui/features/settings/views/settings_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('Clean-room Cryptography & Protocol Verification', () {
    // Offline synthetic fixtures; the phone is deliberately invalid.
    const phone = '10000000000';
    const projectCode = 'TEST0001';
    const propertyCode = 'TEST_PROPERTY_0001';
    const doorId = 'testdoor0001';

    test('§2.1 AES-256-CBC mobile encryption matches synthetic vector', () {
      expect(
        ZhuzherCrypto.encryptMobile(phone),
        equals('kNg9dP5gL9SxFY5889WpWw=='),
      );
    });

    test('§1.2 Device X-Sign matches synthetic vector', () {
      expect(
        ZhuzherCrypto.computeDeviceSign(
          deviceId: '00000000000000000000000000000001',
          timestampMs: '1609459200123',
        ),
        equals('39BDEB4C634733A74E8CD26F1F3C6CE9'),
      );
    });

    test('§5.6 ACS signature matches synthetic getAuthList vector', () {
      const body =
          '{"propertyCode":"$propertyCode","projectCode":"$projectCode","userName":"$phone"}';
      expect(
        ZhuzherCrypto.computeAcsSign(
          jsonBody: body,
          timestampSec: 1609459200,
        ),
        equals('2ef8798850827d087872492bf9bbf020'),
      );
    });

    test('§5.6 ACS signature matches synthetic saveApiLog vector', () {
      const body =
          '{"devId":"","propertyCode":"$propertyCode","projectCode":"$projectCode","logsType":"1","content":"合成测试日志","logsTime":"1609459202000"}';
      expect(
        ZhuzherCrypto.computeAcsSign(
          jsonBody: body,
          timestampSec: 1609459202,
        ),
        equals('c7f5437aa378fb625c6dde80153fb846'),
      );
    });

    test('§6.1 BLE device name matching and candidate filtering', () {
      expect(
        ZhuzherCrypto.isCandidateBleDevice(advertisedName: 'JS-12345678', rssi: -90),
        isTrue,
      );
      expect(
        ZhuzherCrypto.isCandidateBleDevice(advertisedName: 'VD-1234', rssi: -90),
        isFalse,
      );
      expect(
        ZhuzherCrypto.isCandidateBleDevice(advertisedName: 'VD-1234', rssi: -75),
        isTrue,
      );
      expect(
        ZhuzherCrypto.isMatchBleDevice(
          advertisedName: 'JSST-BLE-ACS',
          devId: 'virtual_dev_$projectCode',
        ),
        isTrue,
      );

      final hashHex = ZhuzherCrypto.javaHashCodeHex8(doorId);
      expect(
        ZhuzherCrypto.isMatchBleDevice(
          advertisedName: 'JS-$hashHex',
          devId: doorId,
        ),
        isTrue,
      );
    });

    test('§6.4 & §6.5 BLE frame construction and notification parsing', () {
      final frame = ZhuzherCrypto.buildStandardBleFrame(
        rawPayload: '$projectCode,,,',
        seconds: 15,
        shiftCharacters: true,
      );
      expect(frame[0], equals(0x80));
      expect(frame[1], equals(15));
      expect(frame[2], equals(0x01));
      expect(frame[3], equals(11));

      expect(
        ZhuzherCrypto.parseBleNotification([0xAC, 0x01, 0xC8]).isSuccess,
        isTrue,
      );
      expect(
        ZhuzherCrypto.parseBleNotification([0xAA, 0x03, 0x01, 0x01, 0xBB]).isSuccess,
        isTrue,
      );
      expect(
        ZhuzherCrypto.parseBleNotification([0xAA, 0x03, 0x01, 0x02, 0xBB]).isSuccess,
        isFalse,
      );
    });
  });

  for (final refreshSucceeds in [true, false]) {
    testWidgets(
      refreshSucceeds
          ? 'expired session shows cached Home and resumes requests after refresh'
          : 'expired session shows cached Home and opens Login after failed refresh',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final storage = await LocalStorageService.create();
        await storage.saveTokenData(
          const TokenDataDto(
            accessToken: 'expired-token',
            refreshToken: 'refresh-token',
            expires: 1,
            expiresIn: 3600,
            userId: 'USER-1',
          ),
        );
        const house = HouseInfo(
          houseCode: 'HOUSE-1',
          houseName: '测试房屋',
          buildingCode: 'BUILDING-1',
          buildingName: '测试楼栋',
          projectCode: 'PROJECT-1',
          projectName: '测试社区',
          streetCode: 'STREET-1',
        );
        const door = AccessDevice(
          uniqueKey: 'easygo:DOOR-1',
          id: 'DOOR-1',
          code: 'DOOR-1',
          name: '缓存门禁',
          vendor: DeviceVendorType.easygo,
          supportsBluetooth: true,
          supportsRemote: true,
        );
        await storage.saveAccessMetadata(
          currentHouse: house,
          houses: [house],
          devices: [door],
          podConfig: const PodConfigDto(),
          userMobile: '13800138000',
          userDisplayName: 'User',
        );
        await storage.saveFavoriteDeviceKeys(house.projectCode, {door.uniqueKey});
        await storage.saveCachedQrCode(house.projectCode, 'zze://cached');
        const refreshPath = '/auth/v3/external/oauth/accessToken';
        final requests = <http.Request>[];
        final response = Completer<http.Response>();
        final client = MockClient((request) {
          requests.add(request);
          if (request.url.path == refreshPath) return response.future;
          return Future.value(http.Response('{"code":200,"result":{}}', 200));
        });
        addTearDown(client.close);
        final apiClient = ZhuzherApiClient(
          storage: storage,
          deviceInfo: const DeviceInfo(model: 'Test', osVersion: '1'),
          httpClient: client,
        );
        final authRepository = AuthRepository(apiClient: apiClient, storage: storage);
        await tester.pumpWidget(
          ZhuzherApp(
            storage: storage,
            authRepository: authRepository,
            accessRepository: AccessRepository(
              apiClient: apiClient,
              storage: storage,
              bleService: _StartupBleDoorService(),
            ),
            initialSession: authRepository.restoreCachedSession(),
          ),
        );

        expect(find.byType(HomeScreen), findsOneWidget);
        expect(find.text('缓存门禁'), findsWidgets);
        expect(
          tester.widget<QrPassCard>(find.byType(QrPassCard)).qrPass?.isFromCache,
          isTrue,
        );
        expect(find.text('登录'), findsNothing);

        await tester.pump();
        expect(requests.single.url.path, refreshPath);
        expect(requests.single.headers['authorization'], isNull);

        response.complete(
          refreshSucceeds
              ? http.Response(
                  jsonEncode({
                    'code': 200,
                    'result': const TokenDataDto(
                      accessToken: 'refreshed-token',
                      refreshToken: 'refresh-token',
                      expires: 2000000000,
                      expiresIn: 3600,
                      userId: 'USER-1',
                    ).toJson(),
                  }),
                  200,
                )
              : http.Response('', 401),
        );
        await tester.pumpAndSettle();
        if (refreshSucceeds) {
          expect(find.byType(HomeScreen), findsOneWidget);
          expect(storage.getTokenData()?.accessToken, 'refreshed-token');
          final protectedRequests = requests.skip(1);
          expect(
            protectedRequests.map((request) => request.url.path),
            contains('/p/chaos/snare/api/zhuzher/user/detail'),
          );
          expect(
            protectedRequests.map((request) => request.headers['authorization']),
            everyElement('Bearer refreshed-token'),
          );
        } else {
          expect(find.byType(HomeScreen), findsNothing);
          expect(find.text('登录'), findsOneWidget);
          expect(storage.getTokenData(), isNull);
          expect(requests, hasLength(1));
        }
      },
    );
  }

  testWidgets('LoginScreen renders Material 3 Expressive login form', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final storage = await LocalStorageService.create();
    final apiClient = ZhuzherApiClient(
      storage: storage,
      deviceInfo: const DeviceInfo(model: 'Test Model', osVersion: '1.0'),
    );
    final authRepository = AuthRepository(
      apiClient: apiClient,
      storage: storage,
    );
    final viewModel = LoginViewModel(authRepository: authRepository);

    await tester.pumpWidget(
      M3EMaterialApp(
        data: ExpressiveTheme.lightData(),
        autoTheming: false,
        dynamicColoring: false,
        home: LoginScreen(
          viewModel: viewModel,
          onLoginSuccess: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('开这儿'), findsOneWidget);
    expect(find.text('获取验证码'), findsOneWidget);
    expect(find.text('登录'), findsOneWidget);

    // 1. Content is aligned to the top of SafeArea rather than vertically centered.
    final safeAreaRect = tester.getRect(find.byType(SafeArea));
    final scrollViewRect = tester.getRect(find.byType(SingleChildScrollView));
    expect(scrollViewRect.top, equals(safeAreaRect.top));

    // 2. SMS button aligns vertically with the outlined container of the code field.
    final textFields = find.byType(M3ETextField);
    final phoneFieldFinder = textFields.at(0);
    final codeFieldFinder = textFields.at(1);
    final codeFieldBoxFinder = find
        .descendant(
          of: codeFieldFinder,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is CustomPaint &&
                widget.painter.runtimeType.toString().contains(
                  'M3ETextFieldContainerPainter',
                ),
          ),
        )
        .first;
    final smsButtonFinder = find.ancestor(
      of: find.text('获取验证码'),
      matching: find.byType(M3EButton),
    );

    final codeBoxRect = tester.getRect(codeFieldBoxFinder);
    final smsButtonRect = tester.getRect(smsButtonFinder);
    expect(smsButtonRect.top, closeTo(codeBoxRect.top, 0.1));
    expect(smsButtonRect.bottom, closeTo(codeBoxRect.bottom, 0.1));

    // 3. Submitting without a phone number sets error on phone field, not code field.
    await tester.tap(smsButtonFinder);
    await tester.pumpAndSettle();

    final phoneFieldAfterSmsTap = tester.widget<M3ETextField>(phoneFieldFinder);
    final codeFieldAfterSmsTap = tester.widget<M3ETextField>(codeFieldFinder);
    expect(phoneFieldAfterSmsTap.errorText, equals('请输入有效的 11 位手机号码'));
    expect(codeFieldAfterSmsTap.errorText, isNull);
  });

  testWidgets('SettingsScreen renders account information and logout action', (
    tester,
  ) async {
    const session = UserSession(
      accessToken: 'access-token',
      refreshToken: 'refresh-token',
      expires: 2000000000,
      expiresIn: 3600,
      userId: 'user-123',
      mobile: '13800138000',
      nickname: '测试用户',
    );

    await tester.pumpWidget(
      M3EMaterialApp(
        data: ExpressiveTheme.lightData(),
        autoTheming: false,
        dynamicColoring: false,
        home: SettingsScreen(
          session: session,
          autoUnlockSettings: const AutoUnlockSettings(
            enabled: true,
            radiusMeters: 10,
            priority: AutoUnlockPriority.remoteFirst,
          ),
          onLogout: () async {},
          onLoggedOut: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('设置'), findsOneWidget);
    expect(find.text('账号信息'), findsOneWidget);
    expect(find.text('测试用户'), findsOneWidget);
    expect(find.text('13800138000'), findsOneWidget);
    expect(find.text('user-123'), findsOneWidget);
    expect(find.text('自动解锁'), findsOneWidget);
    expect(find.text('启动时自动开门'), findsOneWidget);
    expect(find.text('10 米'), findsOneWidget);
    expect(find.text('网络优先'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('退出登录'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('关于'), findsOneWidget);
    expect(find.text('在 GitHub 上点个 Star'), findsOneWidget);
    expect(find.text('退出登录'), findsOneWidget);
  });

  testWidgets('SettingsScreen opens GitHub repo link on tap', (tester) async {
    const session = UserSession(
      accessToken: 'access-token',
      refreshToken: 'refresh-token',
      expires: 2000000000,
      expiresIn: 3600,
      userId: 'user-123',
    );
    final openedUris = <Uri>[];

    await tester.pumpWidget(
      M3EMaterialApp(
        data: ExpressiveTheme.lightData(),
        autoTheming: false,
        dynamicColoring: false,
        home: SettingsScreen(
          session: session,
          onLogout: () async {},
          onLoggedOut: () {},
          onOpenUrl: (uri) async {
            openedUris.add(uri);
            return true;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    final starTile = find.text('在 GitHub 上点个 Star');
    await tester.scrollUntilVisible(
      starTile,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(starTile);
    await tester.pumpAndSettle();
    await tester.tap(starTile);
    await tester.pumpAndSettle();

    expect(openedUris, [SettingsScreen.githubRepoUri]);
    expect(find.text('无法打开浏览器，已复制 GitHub 链接'), findsNothing);
  });

  testWidgets('SettingsScreen copies GitHub link when browser cannot open', (
    tester,
  ) async {
    const session = UserSession(
      accessToken: 'access-token',
      refreshToken: 'refresh-token',
      expires: 2000000000,
      expiresIn: 3600,
      userId: 'user-123',
    );
    String? copiedText;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        final args = call.arguments as Map<dynamic, dynamic>?;
        copiedText = args?['text'] as String?;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );

    await tester.pumpWidget(
      M3EMaterialApp(
        data: ExpressiveTheme.lightData(),
        autoTheming: false,
        dynamicColoring: false,
        home: SettingsScreen(
          session: session,
          onLogout: () async {},
          onLoggedOut: () {},
          onOpenUrl: (_) async => false,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final starTile = find.text('在 GitHub 上点个 Star');
    await tester.scrollUntilVisible(
      starTile,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(starTile);
    await tester.pumpAndSettle();
    await tester.tap(starTile);
    await tester.pumpAndSettle();

    expect(copiedText, SettingsScreen.githubRepoUri.toString());
    expect(find.text('无法打开浏览器，已复制 GitHub 链接'), findsOneWidget);
  });

  testWidgets('quick doors reorder by long-pressing the whole card', (
    tester,
  ) async {
    const northDoor = AccessDevice(
      uniqueKey: 'door-north',
      id: 'north',
      code: 'north',
      name: '北门',
      vendor: DeviceVendorType.easygo,
      supportsBluetooth: true,
      supportsRemote: true,
      isFavorite: true,
    );
    const southDoor = AccessDevice(
      uniqueKey: 'door-south',
      id: 'south',
      code: 'south',
      name: '南门',
      vendor: DeviceVendorType.easygo,
      supportsBluetooth: true,
      supportsRemote: true,
      isFavorite: true,
    );
    final reorderedKeys = <List<String>>[];

    await tester.pumpWidget(
      M3EMaterialApp(
        data: ExpressiveTheme.lightData(),
        autoTheming: false,
        dynamicColoring: false,
        home: Scaffold(
          body: QuickDeviceList(
            devices: const [northDoor, southDoor],
            openingDeviceKey: null,
            recentResultFor: (_) => null,
            onOpen: (_) {},
            onReorder: (keys) => reorderedKeys.add([...keys]),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(ReorderableListView), findsNothing);
    expect(find.byType(LongPressDraggable<String>), findsNWidgets(2));
    final northCard = find.byKey(const ValueKey('quick-device-door-north'));
    final southCard = find.byKey(const ValueKey('quick-device-door-south'));
    final gesture = await tester.startGesture(tester.getCenter(northCard));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('北门'), findsNWidgets(2));
    await gesture.moveTo(tester.getCenter(southCard));
    await tester.pump(const Duration(milliseconds: 300));
    await gesture.up();
    await tester.pumpAndSettle();

    expect(reorderedKeys, [
      ['door-south', 'door-north'],
    ]);
  });

  testWidgets('DeviceTile swipe right reveals favorite toggle action and triggers callback', (
    tester,
  ) async {
    const door = AccessDevice(
      uniqueKey: 'test-door-fav',
      id: 'fav-1',
      code: 'fav-1',
      name: '侧门',
      vendor: DeviceVendorType.easygo,
      supportsBluetooth: true,
      supportsRemote: true,
      isFavorite: false,
    );
    var favoriteToggled = false;

    await tester.pumpWidget(
      M3EMaterialApp(
        data: ExpressiveTheme.lightData(),
        autoTheming: false,
        dynamicColoring: false,
        home: Scaffold(
          body: DeviceTile(
            device: door,
            isOpening: false,
            showFavoriteButton: false,
            showLocationButton: false,
            onToggleFavorite: () => favoriteToggled = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('设为常用'), findsNothing);

    // Swipe right (from left to right)
    await tester.drag(find.text('侧门'), const Offset(300, 0));
    await tester.pumpAndSettle();

    expect(find.text('设为常用'), findsOneWidget);
    final actionMaterial = tester.widget<Material>(
      find.byKey(const ValueKey('swipe-favorite-test-door-fav')),
    );
    expect(actionMaterial.borderRadius, equals(BorderRadius.circular(16)));
    expect(
      actionMaterial.color,
      equals(ExpressiveTheme.lightData().colorScheme.primaryContainer),
    );
    await tester.tap(find.text('设为常用'));
    await tester.pumpAndSettle();

    expect(favoriteToggled, isTrue);
  });

  testWidgets('DeviceTile swipe left reveals delete location action and triggers callback', (
    tester,
  ) async {
    const door = AccessDevice(
      uniqueKey: 'test-door-loc',
      id: 'loc-1',
      code: 'loc-1',
      name: '地库门',
      vendor: DeviceVendorType.easygo,
      supportsBluetooth: true,
      supportsRemote: true,
      isFavorite: true,
    );
    var deleteLocationCalled = false;

    await tester.pumpWidget(
      M3EMaterialApp(
        data: ExpressiveTheme.lightData(),
        autoTheming: false,
        dynamicColoring: false,
        home: Scaffold(
          body: DeviceTile(
            device: door,
            isOpening: false,
            hasSavedLocation: true,
            showFavoriteButton: false,
            showLocationButton: false,
            onDeleteLocation: () => deleteLocationCalled = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('删除定位'), findsNothing);

    // Swipe left (from right to left)
    await tester.drag(find.text('地库门'), const Offset(-300, 0));
    await tester.pumpAndSettle();

    expect(find.text('删除定位'), findsOneWidget);
    await tester.tap(find.text('删除定位'));
    await tester.pumpAndSettle();

    expect(deleteLocationCalled, isTrue);
  });

  testWidgets('DeviceTile swipe left can disable location without a saved coordinate', (
    tester,
  ) async {
    const door = AccessDevice(
      uniqueKey: 'test-door-disabled-loc',
      id: 'disabled-loc-1',
      code: 'disabled-loc-1',
      name: '侧门定位',
      vendor: DeviceVendorType.easygo,
      supportsBluetooth: true,
      supportsRemote: true,
    );
    var toggleLocationCalled = false;

    await tester.pumpWidget(
      M3EMaterialApp(
        data: ExpressiveTheme.lightData(),
        autoTheming: false,
        dynamicColoring: false,
        home: Scaffold(
          body: DeviceTile(
            device: door,
            isOpening: false,
            showFavoriteButton: false,
            showLocationButton: false,
            onToggleLocationDisabled: () => toggleLocationCalled = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.drag(find.text('侧门定位'), const Offset(-300, 0));
    await tester.pumpAndSettle();

    expect(find.text('禁用定位'), findsOneWidget);
    await tester.tap(find.text('禁用定位'));
    await tester.pumpAndSettle();

    expect(toggleLocationCalled, isTrue);
  });

  testWidgets('QuickDeviceList supports swipe right to toggle favorite', (
    tester,
  ) async {
    const testDoor = AccessDevice(
      uniqueKey: 'quick-door-1',
      id: 'quick-1',
      code: 'quick-1',
      name: '快捷大门',
      vendor: DeviceVendorType.easygo,
      supportsBluetooth: true,
      supportsRemote: true,
      isFavorite: true,
    );
    AccessDevice? toggledDevice;

    await tester.pumpWidget(
      M3EMaterialApp(
        data: ExpressiveTheme.lightData(),
        autoTheming: false,
        dynamicColoring: false,
        home: Scaffold(
          body: QuickDeviceList(
            devices: const [testDoor],
            openingDeviceKey: null,
            recentResultFor: (_) => null,
            onOpen: (_) {},
            onToggleFavorite: (device) => toggledDevice = device,
            onReorder: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byIcon(M3EIcons.star_rounded), findsNothing);
    expect(find.text('取消常用'), findsNothing);

    // Swipe right to reveal action
    await tester.drag(find.text('快捷大门'), const Offset(300, 0));
    await tester.pumpAndSettle();

    expect(find.text('取消常用'), findsOneWidget);
    await tester.tap(find.text('取消常用'));
    await tester.pumpAndSettle();

    expect(toggledDevice?.uniqueKey, equals('quick-door-1'));
  });

  testWidgets(
    'saved location icon is onSurfaceVariant when far and primary when nearby',
    (tester) async {
      const testDoor = AccessDevice(
        uniqueKey: 'loc-door-1',
        id: 'loc-1',
        code: 'loc-1',
        name: '定位大门',
        vendor: DeviceVendorType.easygo,
        supportsBluetooth: true,
        supportsRemote: true,
      );
      final theme = ExpressiveTheme.lightData();

      // 1. Far away (isLocationNearby: false) -> icon color is onSurfaceVariant
      await tester.pumpWidget(
        M3EMaterialApp(
          data: theme,
          autoTheming: false,
          dynamicColoring: false,
          home: Scaffold(
            body: QuickDeviceList(
              devices: const [testDoor],
              openingDeviceKey: null,
              recentResultFor: (_) => null,
              hasSavedLocation: (_) => true,
              isLocationNearby: (_) => false,
              onOpen: (_) {},
              onReorder: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final farIconFinder = find.byIcon(M3EIcons.location_on_rounded);
      expect(farIconFinder, findsOneWidget);
      final farIcon = tester.widget<Icon>(farIconFinder);
      expect(farIcon.color, equals(theme.colorScheme.onSurfaceVariant));

      // 2. Nearby (isLocationNearby: true) -> icon color is primary
      await tester.pumpWidget(
        M3EMaterialApp(
          data: theme,
          autoTheming: false,
          dynamicColoring: false,
          home: Scaffold(
            body: QuickDeviceList(
              devices: const [testDoor],
              openingDeviceKey: null,
              recentResultFor: (_) => null,
              hasSavedLocation: (_) => true,
              isLocationNearby: (_) => true,
              onOpen: (_) {},
              onReorder: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final nearIconFinder = find.byIcon(M3EIcons.location_on_rounded);
      expect(nearIconFinder, findsOneWidget);
      final nearIcon = tester.widget<Icon>(nearIconFinder);
      expect(nearIcon.color, equals(theme.colorScheme.primary));
    },
  );

  testWidgets(
    'LoginScreen cloud sync imports pairing JSON and connects existing session',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      const testWorkerUrl = 'https://sync.example.com';
      const testSecret = 'super-secret-token-for-cloud-sync-123456';
      final pairingJson = CloudSyncConfig(
        workerUrl: testWorkerUrl,
        secret: testSecret,
      ).toPairingJson();
      const expectedSession = UserSession(
        accessToken: 'cloud-access-token',
        refreshToken: 'cloud-refresh-token',
        expires: 2000000000,
        expiresIn: 3600,
        userId: 'cloud-user-1',
        mobile: '13800138000',
        nickname: '云端用户',
      );

      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData') {
          return <String, dynamic>{'text': pairingJson};
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );

      final storage = await LocalStorageService.create();
      final apiClient = ZhuzherApiClient(
        storage: storage,
        deviceInfo: const DeviceInfo(model: 'Test Model', osVersion: '1.0'),
      );
      final authRepository = _FakeCloudAuthRepository(
        apiClient: apiClient,
        storage: storage,
        onConnectCloudSync: ({required workerUrl, required secret}) async {
          return CloudConnectResult(
            outcome: CloudConnectOutcome.connectedWithSession,
            session: expectedSession,
            config: CloudSyncConfig(workerUrl: workerUrl, secret: secret),
          );
        },
      );
      final viewModel = LoginViewModel(authRepository: authRepository);
      UserSession? loggedInSession;

      await tester.pumpWidget(
        M3EMaterialApp(
          data: ExpressiveTheme.lightData(),
          autoTheming: false,
          dynamicColoring: false,
          home: LoginScreen(
            viewModel: viewModel,
            onLoginSuccess: (session) => loggedInSession = session,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('云同步'));
      await tester.pumpAndSettle();

      final textFields = find.byType(M3ETextField);
      expect(textFields, findsNWidgets(2));
      final workerField = tester.widget<M3ETextField>(textFields.at(0));
      final secretField = tester.widget<M3ETextField>(textFields.at(1));
      expect(workerField.label, equals('Worker 地址'));
      expect(secretField.label, equals('访问密钥'));
      expect(secretField.obscureText, isTrue);

      await tester.tap(find.text('从剪贴板导入配对配置'));
      await tester.pumpAndSettle();

      expect(workerField.controller?.text, equals(testWorkerUrl));
      expect(secretField.controller?.text, equals(testSecret));
      expect(find.text('已导入配对配置'), findsOneWidget);

      await tester.tap(find.text('连接 Worker'));
      await tester.pumpAndSettle();

      expect(loggedInSession?.userId, equals('cloud-user-1'));
    },
  );

  testWidgets(
    'LoginScreen cloud sync reveals SMS initialization when Worker is empty',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      const testWorkerUrl = 'https://sync.example.com';
      const testSecret = 'super-secret-token-for-cloud-sync-123456';
      final storage = await LocalStorageService.create();
      final apiClient = ZhuzherApiClient(
        storage: storage,
        deviceInfo: const DeviceInfo(model: 'Test Model', osVersion: '1.0'),
      );
      final authRepository = _FakeCloudAuthRepository(
        apiClient: apiClient,
        storage: storage,
        onConnectCloudSync: ({required workerUrl, required secret}) async {
          return CloudConnectResult(
            outcome: CloudConnectOutcome.connectedEmpty,
            config: CloudSyncConfig(workerUrl: workerUrl, secret: secret),
          );
        },
      );
      final viewModel = LoginViewModel(authRepository: authRepository);

      await tester.pumpWidget(
        M3EMaterialApp(
          data: ExpressiveTheme.lightData(),
          autoTheming: false,
          dynamicColoring: false,
          home: LoginScreen(
            viewModel: viewModel,
            onLoginSuccess: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('云同步'));
      await tester.pumpAndSettle();

      final textFields = find.byType(M3ETextField);
      await tester.enterText(textFields.at(0), testWorkerUrl);
      await tester.enterText(textFields.at(1), testSecret);
      await tester.tap(find.text('连接 Worker'));
      await tester.pumpAndSettle();

      expect(find.textContaining('已连接 Worker，当前云端暂无凭据'), findsOneWidget);
      expect(find.text('获取验证码'), findsOneWidget);
      expect(find.text('登录并上传凭据'), findsOneWidget);
    },
  );

  testWidgets(
    'SettingsScreen cloud sync masks secret, confirms pairing copy, and splits logout scopes',
    (tester) async {
      const session = UserSession(
        accessToken: 'access-token',
        refreshToken: 'refresh-token',
        expires: 2000000000,
        expiresIn: 3600,
        userId: 'user-123',
        mobile: '13800138000',
        nickname: '测试用户',
      );
      const secret = 'super-secret-token-for-cloud-sync-123456';
      final config = CloudSyncConfig(
        workerUrl: 'https://sync.example.com',
        secret: secret,
        syncedVersion: 3,
        lastRefreshedAt: DateTime.utc(2026, 5, 1, 8, 30),
        lastRefreshStatus: CloudRefreshStatus.ok,
      );
      String? copiedText;
      final logoutScopes = <CloudLogoutScope>[];
      var loggedOutCount = 0;

      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          final args = call.arguments as Map<dynamic, dynamic>?;
          copiedText = args?['text'] as String?;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );

      await tester.pumpWidget(
        M3EMaterialApp(
          data: ExpressiveTheme.lightData(),
          autoTheming: false,
          dynamicColoring: false,
          home: Scaffold(
            body: Builder(
              builder: (context) => M3EButton.filled(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => SettingsScreen(
                      session: session,
                      isCloudSyncMode: true,
                      cloudSyncConfig: config,
                      readCloudSyncConfig: () => config,
                      onSyncCloudNow: () async => const CloudManualSyncResult(
                        status: CloudManualSyncStatus.upToDate,
                        message: '会话已是最新',
                      ),
                      onCloudLogout: (scope) async => logoutScopes.add(scope),
                      onLogout: () async {},
                      onLoggedOut: () => loggedOutCount += 1,
                    ),
                  ),
                ),
                child: const Text('打开设置'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('打开设置'));
      await tester.pumpAndSettle();

      expect(find.text('云同步'), findsOneWidget);
      expect(find.text('sync.example.com'), findsOneWidget);
      expect(find.textContaining(secret), findsNothing);

      final copyPairingTile = find.text('复制配对配置');
      await tester.scrollUntilVisible(
        copyPairingTile,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(copyPairingTile);
      await tester.pumpAndSettle();
      await tester.tap(copyPairingTile);
      await tester.pumpAndSettle();

      expect(find.textContaining('配对配置包含 Worker 地址与访问密钥'), findsOneWidget);
      expect(copiedText, isNull);
      await tester.tap(find.text('复制'));
      await tester.pumpAndSettle();
      expect(copiedText, equals(config.toPairingJson()));

      // Wait for the copy confirmation snackbar to dismiss so it does not
      // obscure the logout button scrolled near the bottom edge.
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();

      final logoutButton = find.text('退出登录');
      await tester.scrollUntilVisible(
        logoutButton,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(logoutButton);
      await tester.pumpAndSettle();
      await tester.tap(logoutButton);
      await tester.pumpAndSettle();
      expect(find.text('仅退出本机'), findsOneWidget);
      expect(find.text('清空云端并退出'), findsOneWidget);

      await tester.tap(find.text('仅退出本机'));
      await tester.pumpAndSettle();
      expect(logoutScopes, equals([CloudLogoutScope.localOnly]));
      expect(loggedOutCount, equals(1));

      // Re-open settings and test clearCloudAndLogout scope.
      await tester.tap(find.text('打开设置'));
      await tester.pumpAndSettle();
      final logoutButton2 = find.text('退出登录');
      await tester.scrollUntilVisible(
        logoutButton2,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(logoutButton2);
      await tester.pumpAndSettle();
      await tester.tap(logoutButton2);
      await tester.pumpAndSettle();
      await tester.tap(find.text('清空云端并退出'));
      await tester.pumpAndSettle();

      expect(
        logoutScopes,
        equals([
          CloudLogoutScope.localOnly,
          CloudLogoutScope.clearCloudAndLogout,
        ]),
      );
      expect(loggedOutCount, equals(2));
    },
  );
}

class _StartupBleDoorService extends BleDoorService {
  @override
  Future<void> startScan({
    Duration timeout = const Duration(seconds: 6),
    bool clearPrevious = false,
  }) async {}

  @override
  Future<void> stopScan() async {}
}

class _FakeCloudAuthRepository extends AuthRepository {
  final Future<CloudConnectResult> Function({
    required String workerUrl,
    required String secret,
  })
  onConnectCloudSync;

  _FakeCloudAuthRepository({
    required super.apiClient,
    required super.storage,
    required this.onConnectCloudSync,
  });

  @override
  Future<CloudConnectResult> connectCloudSync({
    required String workerUrl,
    required String secret,
  }) => onConnectCloudSync(workerUrl: workerUrl, secret: secret);
}
