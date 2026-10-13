import 'package:flutter_app/data/models/api_models.dart';
import 'package:flutter_app/data/services/local_storage_service.dart';
import 'package:flutter_app/domain/models/access_device.dart';
import 'package:flutter_app/domain/models/house_info.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const house = HouseInfo(
    houseCode: 'HOUSE-1',
    houseName: '1 栋 101',
    buildingCode: 'BUILDING-1',
    buildingName: '1 栋',
    projectCode: 'PROJECT-1',
    projectName: '测试社区',
    streetCode: 'STREET-1',
  );
  const device = AccessDevice(
    uniqueKey: 'wr:DOOR-1',
    id: 'DOOR-1',
    code: 'DOOR-1',
    name: '北门',
    deviceType: '万睿',
    deviceModel: 'WR-1',
    vendor: DeviceVendorType.wanrui,
    supportsBluetooth: true,
    supportsRemote: true,
    houseCode: 'HOUSE-1',
    buildingCode: 'BUILDING-1',
    projectCode: 'PROJECT-1',
    wrOpenType: '3',
    wrDevPwd: 'synthetic-password',
  );
  const podConfig = PodConfigDto(
    modeType: 2,
    modes: ['RUIYIXING', 'QR_CODE'],
    interactive: 0,
  );

  Future<LocalStorageService> createStorage({String userId = 'USER-1'}) async {
    SharedPreferences.setMockInitialValues({});
    final storage = await LocalStorageService.create();
    await storage.saveTokenData(
      TokenDataDto(
        accessToken: 'access-token',
        refreshToken: 'refresh-token',
        expires: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
        expiresIn: 3600,
        userId: userId,
      ),
    );
    return storage;
  }

  Future<void> saveFixture(
    LocalStorageService storage, {
    required DateTime cachedAt,
  }) {
    return storage.saveAccessMetadata(
      currentHouse: house,
      houses: const [house],
      devices: const [device],
      podConfig: podConfig,
      userMobile: '13800138000',
      userDisplayName: '测试用户',
      cachedAt: cachedAt,
    );
  }

  test('access metadata cache round-trips door-opening fields', () async {
    final storage = await createStorage();
    final cachedAt = DateTime.utc(2026, 10, 13, 1);
    await saveFixture(storage, cachedAt: cachedAt);

    final cache = storage.getCachedAccessMetadata(
      now: cachedAt.add(const Duration(hours: 1)),
    );

    expect(cache, isNotNull);
    expect(cache!.userId, 'USER-1');
    expect(cache.currentHouse.projectCode, 'PROJECT-1');
    expect(cache.houses.single.houseCode, 'HOUSE-1');
    expect(cache.podConfig.usesNewEncryptInfoQr, isTrue);
    expect(cache.userMobile, '13800138000');
    expect(cache.userDisplayName, '测试用户');
    expect(cache.devices.single.vendor, DeviceVendorType.wanrui);
    expect(cache.devices.single.supportsBluetooth, isTrue);
    expect(cache.devices.single.wrOpenType, '3');
    expect(cache.devices.single.wrDevPwd, 'synthetic-password');
    expect(cache.devices.single.matchedBlePeripheral, isNull);
  });

  test('cache is rejected after account changes', () async {
    final storage = await createStorage();
    final cachedAt = DateTime.utc(2026, 10, 13);
    await saveFixture(storage, cachedAt: cachedAt);
    await storage.saveTokenData(
      const TokenDataDto(
        accessToken: 'other-access-token',
        refreshToken: 'other-refresh-token',
        expires: 2000000000,
        expiresIn: 3600,
        userId: 'USER-2',
      ),
    );

    expect(storage.getCachedAccessMetadata(now: cachedAt), isNull);
  });

  test('cache expires after the access metadata freshness window', () async {
    final storage = await createStorage();
    final cachedAt = DateTime.utc(2026, 10, 1);
    await saveFixture(storage, cachedAt: cachedAt);

    expect(
      storage.getCachedAccessMetadata(
        now: cachedAt.add(LocalStorageService.accessMetadataMaxAge),
      ),
      isNotNull,
    );
    expect(
      storage.getCachedAccessMetadata(
        now: cachedAt
            .add(LocalStorageService.accessMetadataMaxAge)
            .add(const Duration(milliseconds: 1)),
      ),
      isNull,
    );
  });

  test('logout clears cached access metadata', () async {
    final storage = await createStorage();
    final cachedAt = DateTime.utc(2026, 10, 13);
    await saveFixture(storage, cachedAt: cachedAt);
    await storage.saveProjectCode('PROJECT-1');
    await storage.saveCachedQrCode('PROJECT-1', 'synthetic-qr-payload');

    await storage.clearSession();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('access_metadata_cache_v1'), isNull);
    expect(storage.getCachedQrCode('PROJECT-1'), isNull);
  });
}
