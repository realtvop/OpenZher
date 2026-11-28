import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_app/data/services/app_info_service.dart';
import 'package:flutter_app/data/services/app_update_service.dart';
import 'package:flutter_app/data/services/local_storage_service.dart';
import 'package:flutter_app/domain/models/app_update.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const appInfoChannel = MethodChannel('github.realtvop.openzher/app_info');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() => SharedPreferences.setMockInitialValues({}));

  tearDown(() => messenger.setMockMethodCallHandler(appInfoChannel, null));

  group('SemanticVersion', () {
    test('parses valid tags and rejects invalid strings', () {
      final v1 = SemanticVersion.tryParse('v1.2.3');
      final v2 = SemanticVersion.tryParse('V1.10.0-beta.2+42');
      expect(v1, isNotNull);
      expect(v1!.normalized, '1.2.3');
      expect(v2, isNotNull);
      expect(v2!.normalized, '1.10.0-beta.2');

      expect(SemanticVersion.tryParse(''), isNull);
      expect(SemanticVersion.tryParse('1.2'), isNull);
      expect(SemanticVersion.tryParse('v1.02.3'), isNull);
      expect(SemanticVersion.tryParse('v1.2.3-'), isNull);
    });

    test('compares major, minor, patch, and prerelease precedence', () {
      final v120 = SemanticVersion.tryParse('v1.2.0')!;
      final v1100 = SemanticVersion.tryParse('v1.10.0')!;
      final beta1 = SemanticVersion.tryParse('v1.0.0-beta.1')!;
      final beta2 = SemanticVersion.tryParse('v1.0.0-beta.2')!;
      final release = SemanticVersion.tryParse('v1.0.0')!;

      expect(v1100.isNewerThan(v120), isTrue);
      expect(v120.isNewerThan(v1100), isFalse);
      expect(beta2.isNewerThan(beta1), isTrue);
      expect(release.isNewerThan(beta2), isTrue);
      expect(beta2.isNewerThan(release), isFalse);
    });
  });

  group('AppInfoService', () {
    test('loads normalized version from native method channel', () async {
      messenger.setMockMethodCallHandler(appInfoChannel, (call) async {
        expect(call.method, 'getAppVersion');
        return {'versionName': ' 1.2.3\n', 'buildNumber': ' 12 '};
      });

      final version = await AppInfoService.load();
      expect(version.versionName, '1.2.3');
      expect(version.buildNumber, '12');
      expect(version.displayLabel, 'v1.2.3 (12)');
    });

    test('returns unknown on missing channel or platform exception', () async {
      expect(await AppInfoService.load(), AppVersion.unknown);

      messenger.setMockMethodCallHandler(appInfoChannel, (_) async {
        throw PlatformException(code: 'unavailable');
      });
      expect(await AppInfoService.load(), AppVersion.unknown);
    });
  });

  group('AppUpdateService', () {
    test(
      'silent check returns newer release, throttles 24h, and respects ignore',
      () async {
        final storage = await LocalStorageService.create();
        var now = DateTime.utc(2026, 11, 28, 12, 0);
        var requestCount = 0;
        final client = MockClient((request) async {
          requestCount += 1;
          expect(request.url, AppUpdateService.latestReleaseApiUri);
          return http.Response(
            jsonEncode({
              'tag_name': 'v1.1.0',
              'html_url': 'https://github.com/realtvop/OpenZher/releases/tag/v1.1.0',
              'draft': false,
              'prerelease': false,
            }),
            200,
          );
        });
        addTearDown(client.close);

        final service = AppUpdateService(
          storage: storage,
          currentVersion: const AppVersion(versionName: '1.0.0', buildNumber: '1'),
          httpClient: client,
          clock: () => now,
        );

        final first = await service.checkForUpdateSilently();
        expect(first, isNotNull);
        expect(first!.tagName, 'v1.1.0');
        expect(first.displayVersion, 'v1.1.0');
        expect(requestCount, 1);

        // Within 24h cooldown: no network call.
        now = now.add(const Duration(hours: 23));
        expect(await service.checkForUpdateSilently(), isNull);
        expect(requestCount, 1);

        // After ignoring v1.1.0 and past 24h: still suppressed.
        await service.ignoreRelease(first);
        now = now.add(const Duration(hours: 2));
        expect(await service.checkForUpdateSilently(), isNull);
        expect(requestCount, 2);

        // Manual check bypasses cooldown and ignored tag.
        final manual = await service.checkForUpdateManually();
        expect(manual.status, UpdateCheckStatus.updateAvailable);
        expect(manual.release?.tagName, 'v1.1.0');
        expect(requestCount, 3);
      },
    );

    test('manual check returns upToDate and failed states cleanly', () async {
      final storage = await LocalStorageService.create();
      var statusCode = 200;
      var body = jsonEncode({
        'tag_name': 'v1.0.0',
        'html_url': 'https://github.com/realtvop/OpenZher/releases/tag/v1.0.0',
        'draft': false,
        'prerelease': false,
      });
      final client = MockClient(
        (_) async => http.Response(body, statusCode),
      );
      addTearDown(client.close);

      final service = AppUpdateService(
        storage: storage,
        currentVersion: const AppVersion(versionName: '1.0.0', buildNumber: '1'),
        httpClient: client,
      );

      final upToDate = await service.checkForUpdateManually();
      expect(upToDate.status, UpdateCheckStatus.upToDate);

      statusCode = 404;
      body = '{}';
      final notFound = await service.checkForUpdateManually();
      expect(notFound.status, UpdateCheckStatus.failed);
      expect(notFound.errorMessage, '暂未发布正式版本');
    });

    test('silent check ignores errors, drafts, and prereleases', () async {
      final storage = await LocalStorageService.create();
      final draftClient = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'tag_name': 'v1.2.0',
            'html_url': 'https://github.com/realtvop/OpenZher/releases/tag/v1.2.0',
            'draft': true,
            'prerelease': false,
          }),
          200,
        ),
      );
      addTearDown(draftClient.close);

      final draftService = AppUpdateService(
        storage: storage,
        currentVersion: const AppVersion(versionName: '1.0.0', buildNumber: '1'),
        httpClient: draftClient,
      );
      expect(await draftService.checkForUpdateSilently(), isNull);

      final errorClient = MockClient(
        (_) async => throw TimeoutException('timed out'),
      );
      addTearDown(errorClient.close);
      final errorService = AppUpdateService(
        storage: storage,
        currentVersion: const AppVersion(versionName: '1.0.0', buildNumber: '1'),
        httpClient: errorClient,
      );
      expect(await errorService.checkForUpdateSilently(), isNull);
    });

    test('clearSession preserves update check timestamp and ignored tag', () async {
      final storage = await LocalStorageService.create();
      final checkedAt = DateTime.utc(2026, 11, 28, 8, 30);
      await storage.saveUpdateLastCheckedAt(checkedAt);
      await storage.saveIgnoredUpdateTag('v1.1.0');

      await storage.clearSession();

      expect(storage.getUpdateLastCheckedAt(), checkedAt);
      expect(storage.getIgnoredUpdateTag(), 'v1.1.0');
    });
  });
}
