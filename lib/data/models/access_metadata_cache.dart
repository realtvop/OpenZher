import '../../domain/models/access_device.dart';
import '../../domain/models/house_info.dart';
import 'api_models.dart';

/// Persisted access-control data used to make the home screen usable before
/// the first network refresh finishes.
class AccessMetadataCache {
  static const int currentSchemaVersion = 1;

  final String userId;
  final DateTime cachedAt;
  final HouseInfo currentHouse;
  final HouseInfo? mainHouse;
  final List<HouseInfo> houses;
  final List<AccessDevice> devices;
  final PodConfigDto podConfig;
  final String userMobile;
  final String userDisplayName;

  const AccessMetadataCache({
    required this.userId,
    required this.cachedAt,
    required this.currentHouse,
    this.mainHouse,
    required this.houses,
    required this.devices,
    required this.podConfig,
    required this.userMobile,
    required this.userDisplayName,
  });

  factory AccessMetadataCache.fromJson(Map<String, dynamic> json) {
    final schemaVersion = json['schemaVersion'];
    if (schemaVersion != currentSchemaVersion) {
      throw const FormatException('Unsupported access metadata cache version');
    }

    final rawHouses = json['houses'];
    final rawDevices = json['devices'];
    if (rawHouses is! List || rawDevices is! List) {
      throw const FormatException('Invalid access metadata cache');
    }

    return AccessMetadataCache(
      userId: (json['userId'] ?? '').toString(),
      cachedAt: DateTime.fromMillisecondsSinceEpoch(
        _intValue(json['cachedAt']),
        isUtc: true,
      ),
      currentHouse: _houseFromJson(_stringMap(json['currentHouse'])),
      mainHouse: json['mainHouse'] is Map
          ? _houseFromJson(_stringMap(json['mainHouse']))
          : null,
      houses: rawHouses
          .map((value) => _houseFromJson(_stringMap(value)))
          .toList(growable: false),
      devices: rawDevices
          .map((value) => _deviceFromJson(_stringMap(value)))
          .toList(growable: false),
      podConfig: PodConfigDto.fromJson(_stringMap(json['podConfig'])),
      userMobile: (json['userMobile'] ?? '').toString(),
      userDisplayName: (json['userDisplayName'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'schemaVersion': currentSchemaVersion,
      'userId': userId,
      'cachedAt': cachedAt.toUtc().millisecondsSinceEpoch,
      'currentHouse': _houseToJson(currentHouse),
      if (mainHouse case final house?) 'mainHouse': _houseToJson(house),
      'houses': houses.map(_houseToJson).toList(growable: false),
      'devices': devices.map(_deviceToJson).toList(growable: false),
      'podConfig': {
        'modeType': podConfig.modeType,
        'modes': podConfig.modes,
        'interactive': podConfig.interactive,
      },
      'userMobile': userMobile,
      'userDisplayName': userDisplayName,
    };
  }
}

Map<String, dynamic> _houseToJson(HouseInfo house) {
  return {
    'houseCode': house.houseCode,
    'houseName': house.houseName,
    'buildingCode': house.buildingCode,
    'buildingName': house.buildingName,
    'projectCode': house.projectCode,
    'projectName': house.projectName,
    'streetCode': house.streetCode,
  };
}

HouseInfo _houseFromJson(Map<String, dynamic> json) {
  return HouseInfo(
    houseCode: (json['houseCode'] ?? '').toString(),
    houseName: (json['houseName'] ?? '').toString(),
    buildingCode: (json['buildingCode'] ?? '').toString(),
    buildingName: (json['buildingName'] ?? '').toString(),
    projectCode: (json['projectCode'] ?? '').toString(),
    projectName: (json['projectName'] ?? '').toString(),
    streetCode: (json['streetCode'] ?? '').toString(),
  );
}

Map<String, dynamic> _deviceToJson(AccessDevice device) {
  return {
    'uniqueKey': device.uniqueKey,
    'id': device.id,
    'code': device.code,
    'name': device.name,
    'deviceType': device.deviceType,
    'deviceModel': device.deviceModel,
    'vendor': device.vendor.name,
    'supportsBluetooth': device.supportsBluetooth,
    'supportsRemote': device.supportsRemote,
    'isOnline': device.isOnline,
    'houseCode': device.houseCode,
    'buildingCode': device.buildingCode,
    'projectCode': device.projectCode,
    'wrOpenType': device.wrOpenType,
    'wrDevPwd': device.wrDevPwd,
  };
}

AccessDevice _deviceFromJson(Map<String, dynamic> json) {
  return AccessDevice(
    uniqueKey: (json['uniqueKey'] ?? '').toString(),
    id: (json['id'] ?? '').toString(),
    code: (json['code'] ?? '').toString(),
    name: (json['name'] ?? '').toString(),
    deviceType: (json['deviceType'] ?? '').toString(),
    deviceModel: (json['deviceModel'] ?? '').toString(),
    vendor: DeviceVendorType.values.byName((json['vendor'] ?? '').toString()),
    supportsBluetooth: json['supportsBluetooth'] == true,
    supportsRemote: json['supportsRemote'] == true,
    isOnline: json['isOnline'] != false,
    houseCode: _nullableString(json['houseCode']),
    buildingCode: _nullableString(json['buildingCode']),
    projectCode: _nullableString(json['projectCode']),
    wrOpenType: _nullableString(json['wrOpenType']),
    wrDevPwd: _nullableString(json['wrDevPwd']),
  );
}

Map<String, dynamic> _stringMap(Object? value) {
  if (value is! Map) {
    throw const FormatException('Expected a JSON object');
  }
  return value.map((key, item) => MapEntry(key.toString(), item));
}

int _intValue(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.parse(value);
  throw const FormatException('Expected an integer');
}

String? _nullableString(Object? value) => value?.toString();
