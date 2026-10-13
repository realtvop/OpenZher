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
  final southDoorLocation = DoorLocation(
    deviceKey: 'wr:DOOR-2',
    deviceName: '南门',
    latitude: 25.032,
    longitude: 121.5654,
    accuracyMeters: 5,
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
    );
    final restored = AutoUnlockSettings.fromJson(settings.toJson());

    expect(restored.enabled, isTrue);
    expect(restored.radiusMeters, AutoUnlockSettings.maximumRadiusMeters);
    expect(restored.priority, AutoUnlockPriority.bluetoothFirst);
    expect(restored.doorLocations['wr:DOOR-1']?.deviceName, '北门');
  });

  test('coordinate distance supports meter-scale trigger checks', () {
    final distance = distanceBetweenCoordinates(
      latitudeA: 25.033,
      longitudeA: 121.5654,
      latitudeB: 25.03309,
      longitudeB: 121.5654,
    );

    expect(distance, closeTo(10, 0.2));
  });

  test('recorded door order is normalized and survives serialization', () {
    final settings = AutoUnlockSettings(
      doorLocations: {
        doorLocation.deviceKey: doorLocation,
        southDoorLocation.deviceKey: southDoorLocation,
      },
      doorOrder: [
        southDoorLocation.deviceKey,
        southDoorLocation.deviceKey,
        'missing-door',
      ],
    );

    expect(settings.orderedDoorKeys, [
      southDoorLocation.deviceKey,
      doorLocation.deviceKey,
    ]);

    final restored = AutoUnlockSettings.fromJson(settings.toJson());
    expect(restored.orderedDoorKeys, [
      southDoorLocation.deviceKey,
      doorLocation.deviceKey,
    ]);
  });

  test('newly recorded doors are appended to the existing order', () {
    final settings = AutoUnlockSettings(
      doorLocations: {doorLocation.deviceKey: doorLocation},
    ).withDoorLocation(southDoorLocation);

    expect(settings.orderedDoorKeys, [
      doorLocation.deviceKey,
      southDoorLocation.deviceKey,
    ]);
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
