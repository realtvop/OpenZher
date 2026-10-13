import 'package:flutter_app/data/models/api_models.dart';
import 'package:flutter_app/data/services/local_storage_service.dart';
import 'package:flutter_app/domain/models/auto_unlock_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final doorLocation = DoorLocation(
    deviceKey: 'wr:DOOR-1',
    deviceName: '北门',
    latitude: 25.033,
    longitude: 121.5654,
    accuracyMeters: 6,
    savedAt: DateTime.utc(2026, 10, 13),
  );

  Future<LocalStorageService> storageFor(String userId) async {
    final storage = await LocalStorageService.create();
    await storage.saveTokenData(
      TokenDataDto(
        accessToken: 'access-$userId',
        refreshToken: 'refresh-$userId',
        expires: 2000000000,
        expiresIn: 3600,
        userId: userId,
      ),
    );
    return storage;
  }

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('settings clamp radius and round-trip recorded door locations', () {
    final settings = AutoUnlockSettings(
      enabled: true,
      radiusMeters: 99,
      priority: AutoUnlockPriority.bluetoothFirst,
      doorLocations: {'wr:DOOR-1': doorLocation},
      disabledDoorLocationKeys: const {'wr:DOOR-2'},
    );
    final restored = AutoUnlockSettings.fromJson(settings.toJson());

    expect(restored.enabled, isTrue);
    expect(restored.radiusMeters, AutoUnlockSettings.maximumRadiusMeters);
    expect(restored.priority, AutoUnlockPriority.bluetoothFirst);
    expect(restored.doorLocations['wr:DOOR-1']?.deviceName, '北门');
    expect(restored.disabledDoorLocationKeys, {'wr:DOOR-2'});
  });

  test(
    'disabling a door location is reversible and preserves its coordinates',
    () {
      final settings = AutoUnlockSettings(
        doorLocations: {'wr:DOOR-1': doorLocation},
      );

      final disabled = settings.withDoorLocationDisabled(
        doorLocation.deviceKey,
        disabled: true,
      );
      final enabled = disabled.withDoorLocationDisabled(
        doorLocation.deviceKey,
        disabled: false,
      );

      expect(
        disabled.disabledDoorLocationKeys,
        contains(doorLocation.deviceKey),
      );
      expect(disabled.doorLocations[doorLocation.deviceKey], doorLocation);
      expect(enabled.disabledDoorLocationKeys, isEmpty);
    },
  );

  test('coordinate distance supports meter-scale trigger checks', () {
    final distance = distanceBetweenCoordinates(
      latitudeA: 25.033,
      longitudeA: 121.5654,
      latitudeB: 25.03309,
      longitudeB: 121.5654,
    );

    expect(distance, closeTo(10, 0.2));
  });

  test('removing a door location preserves the remaining locations', () {
    final otherLocation = DoorLocation(
      deviceKey: 'wr:DOOR-2',
      deviceName: '南门',
      latitude: 25.034,
      longitude: 121.5654,
      accuracyMeters: 5,
      savedAt: DateTime.utc(2026, 10, 13),
    );
    final settings = AutoUnlockSettings(
      doorLocations: {
        doorLocation.deviceKey: doorLocation,
        otherLocation.deviceKey: otherLocation,
      },
    );

    final updated = settings.withoutDoorLocation(doorLocation.deviceKey);

    expect(updated.doorLocations, contains(otherLocation.deviceKey));
    expect(updated.doorLocations, isNot(contains(doorLocation.deviceKey)));
    expect(settings.doorLocations, contains(doorLocation.deviceKey));
  });

  test('auto-unlock preferences are scoped to the signed-in account', () async {
    final storage = await storageFor('USER-1');
    await storage.saveAutoUnlockSettings(
      AutoUnlockSettings(
        enabled: true,
        radiusMeters: 15,
        doorLocations: {'wr:DOOR-1': doorLocation},
      ),
    );

    expect(storage.getAutoUnlockSettings().enabled, isTrue);
    expect(storage.getAutoUnlockSettings().radiusMeters, 15);

    await storage.saveTokenData(
      const TokenDataDto(
        accessToken: 'other-access',
        refreshToken: 'other-refresh',
        expires: 2000000000,
        expiresIn: 3600,
        userId: 'USER-2',
      ),
    );

    expect(storage.getAutoUnlockSettings().enabled, isFalse);
    expect(storage.getAutoUnlockSettings().doorLocations, isEmpty);
  });

  test('large-offset correction threshold filters ordinary GPS drift', () {
    expect(
      const AutoUnlockSettings(radiusMeters: 5).correctionThresholdMeters,
      30,
    );
    expect(
      const AutoUnlockSettings(radiusMeters: 20).correctionThresholdMeters,
      40,
    );
  });
}
