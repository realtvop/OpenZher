import 'package:flutter/services.dart';
import 'package:flutter_app/data/crypto/zhuzher_crypto.dart';
import 'package:flutter_app/data/repositories/auth_repository.dart';
import 'package:flutter_app/data/services/api_client.dart';
import 'package:flutter_app/data/services/device_info_service.dart';
import 'package:flutter_app/data/services/local_storage_service.dart';
import 'package:flutter_app/domain/models/access_device.dart';
import 'package:flutter_app/domain/models/auto_unlock_settings.dart';
import 'package:flutter_app/domain/models/user_session.dart';
import 'package:flutter_app/ui/core/theme/expressive_theme.dart';
import 'package:flutter_app/ui/features/auth/view_models/login_view_model.dart';
import 'package:flutter_app/ui/features/auth/views/login_screen.dart';
import 'package:flutter_app/ui/features/home/views/widgets/device_tile.dart';
import 'package:flutter_app/ui/features/home/views/widgets/quick_device_list.dart';
import 'package:flutter_app/ui/features/settings/views/settings_screen.dart';
import 'package:flutter_test/flutter_test.dart';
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
}
