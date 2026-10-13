import 'package:flutter_app/data/crypto/zhuzher_crypto.dart';
import 'package:flutter_app/data/repositories/auth_repository.dart';
import 'package:flutter_app/data/services/api_client.dart';
import 'package:flutter_app/data/services/device_info_service.dart';
import 'package:flutter_app/data/services/local_storage_service.dart';
import 'package:flutter_app/domain/models/auto_unlock_settings.dart';
import 'package:flutter_app/domain/models/user_session.dart';
import 'package:flutter_app/ui/core/theme/expressive_theme.dart';
import 'package:flutter_app/ui/features/auth/view_models/login_view_model.dart';
import 'package:flutter_app/ui/features/auth/views/login_screen.dart';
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

  testWidgets('LoginScreen renders Material 3 Expressive login form', (tester) async {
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
    expect(find.text('自动解锁'), findsOneWidget);
    expect(find.text('启动时自动开门'), findsOneWidget);
    expect(find.text('10 米'), findsOneWidget);
    expect(find.text('网络优先'), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(find.text('测试用户'), findsOneWidget);
    expect(find.text('13800138000'), findsOneWidget);
    expect(find.text('user-123'), findsOneWidget);
    expect(find.text('退出登录'), findsOneWidget);
  });

  testWidgets('allowed doors use whole-card long-press reordering', (
    tester,
  ) async {
    final reorderedKeys = <List<String>>[];
    final now = DateTime.utc(2026, 10, 13);
    final locations = {
      'door-north': DoorLocation(
        deviceKey: 'door-north',
        deviceName: '北门',
        latitude: 25,
        longitude: 121,
        accuracyMeters: 5,
        savedAt: now,
      ),
      'door-south': DoorLocation(
        deviceKey: 'door-south',
        deviceName: '南门',
        latitude: 25,
        longitude: 121,
        accuracyMeters: 5,
        savedAt: now,
      ),
    };

    await tester.pumpWidget(
      M3EMaterialApp(
        data: ExpressiveTheme.lightData(),
        autoTheming: false,
        dynamicColoring: false,
        home: SettingsScreen(
          session: const UserSession(
            accessToken: 'access-token',
            refreshToken: 'refresh-token',
            expires: 2000000000,
            expiresIn: 3600,
            userId: 'user-123',
          ),
          autoUnlockSettings: AutoUnlockSettings(
            enabled: true,
            doorLocations: locations,
          ),
          onAutoUnlockDoorOrderChanged: (keys) async {
            reorderedKeys.add([...keys]);
          },
          onLogout: () async {},
          onLoggedOut: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -500));
    await tester.pumpAndSettle();

    expect(find.byType(ReorderableListView), findsNothing);
    expect(find.byType(LongPressDraggable<String>), findsNWidgets(2));

    final northCard = find.byKey(const ValueKey('auto-unlock-door-door-north'));
    final southCard = find.byKey(const ValueKey('auto-unlock-door-door-south'));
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
}
