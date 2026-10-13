import '../../domain/models/access_device.dart';
import '../../domain/models/house_info.dart';
import '../../domain/models/user_session.dart';
import '../crypto/zhuzher_crypto.dart';

class ApiException implements Exception {
  final int code;
  final String message;
  final Map<String, dynamic>? rawResult;

  const ApiException({
    required this.code,
    required this.message,
    this.rawResult,
  });

  bool get isGraphicCaptchaRequired => code == 700;

  @override
  String toString() => message.isNotEmpty ? message : '请求失败 ($code)';
}

/// §2.3 `TokenData` returned by `/linksail/api/mobile/login` and `/auth/v3/external/oauth/accessToken`.
class TokenDataDto {
  final String accessToken;
  final String refreshToken;
  final int expires;
  final int expiresIn;
  final String userId;
  final String scope;
  final String tokenType;

  const TokenDataDto({
    required this.accessToken,
    required this.refreshToken,
    required this.expires,
    required this.expiresIn,
    required this.userId,
    this.scope = 'all',
    this.tokenType = 'Bearer',
  });

  factory TokenDataDto.fromJson(Map<String, dynamic> json) {
    return TokenDataDto(
      accessToken: (json['accessToken'] ?? '').toString(),
      refreshToken: (json['refreshToken'] ?? '').toString(),
      expires: _parseInt(json['expires']),
      expiresIn: _parseInt(json['expiresIn'], fallback: 604800),
      userId: (json['userID'] ?? json['userId'] ?? '').toString(),
      scope: (json['scope'] ?? 'all').toString(),
      tokenType: (json['tokenType'] ?? 'Bearer').toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'accessToken': accessToken,
      'refreshToken': refreshToken,
      'expires': expires,
      'expiresIn': expiresIn,
      'userID': userId,
      'scope': scope,
      'tokenType': tokenType,
    };
  }

  UserSession toDomain({
    String? v1AccessToken,
    String? mobile,
    String? nickname,
  }) {
    return UserSession(
      accessToken: accessToken,
      refreshToken: refreshToken,
      expires: expires,
      expiresIn: expiresIn,
      userId: userId,
      tokenType: tokenType,
      v1AccessToken: v1AccessToken,
      mobile: mobile,
      nickname: nickname,
    );
  }
}

/// §2.4 `V1TokenData` returned by `GET /p/v1token`.
class V1TokenDto {
  final String accessToken;
  final String refreshToken;
  final int expires;
  final String tokenType;

  const V1TokenDto({
    required this.accessToken,
    required this.refreshToken,
    required this.expires,
    this.tokenType = 'Bearer',
  });

  factory V1TokenDto.fromJson(Map<String, dynamic> json) {
    return V1TokenDto(
      accessToken: (json['accessToken'] ?? '').toString(),
      refreshToken: (json['refreshToken'] ?? '').toString(),
      expires: _parseInt(json['expires']),
      tokenType: (json['tokenType'] ?? 'Bearer').toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'accessToken': accessToken,
      'refreshToken': refreshToken,
      'expires': expires,
      'tokenType': tokenType,
    };
  }
}

/// §5.1 `GET /p/chaos/snare/api/zhuzher/user/detail`.
class UserDetailDto {
  final String id;
  final String nickname;
  final String fullname;
  final String realname;
  final String mobile;
  final String mainHouseCode;
  final String mainHouseName;
  final String mainBuildingCode;
  final String mainBuildingName;
  final String mainProjectCode;
  final String mainProjectName;
  final String mainStreetCode;

  const UserDetailDto({
    required this.id,
    required this.nickname,
    required this.fullname,
    required this.realname,
    required this.mobile,
    required this.mainHouseCode,
    required this.mainHouseName,
    required this.mainBuildingCode,
    required this.mainBuildingName,
    required this.mainProjectCode,
    required this.mainProjectName,
    this.mainStreetCode = '',
  });

  factory UserDetailDto.fromJson(Map<String, dynamic> json) {
    return UserDetailDto(
      id: (json['id'] ?? '').toString(),
      nickname: (json['nickname'] ?? '').toString(),
      fullname: (json['fullname'] ?? '').toString(),
      realname: (json['realname'] ?? '').toString(),
      mobile: (json['mobile'] ?? '').toString(),
      mainHouseCode: (json['mainHouseCode'] ?? '').toString(),
      mainHouseName: (json['mainHouseName'] ?? '').toString(),
      // Note original typo in Zhuzher backend: `mainBuidingCode`
      mainBuildingCode:
          (json['mainBuidingCode'] ?? json['mainBuildingCode'] ?? '').toString(),
      mainBuildingName: (json['mainBuildingName'] ?? '').toString(),
      mainProjectCode: (json['mainProjectCode'] ?? '').toString(),
      mainProjectName: (json['mainProjectName'] ?? '').toString(),
      mainStreetCode: (json['mainStreetCode'] ?? '').toString(),
    );
  }

  String get bestDisplayName {
    if (fullname.isNotEmpty) return fullname;
    if (realname.isNotEmpty) return realname;
    if (nickname.isNotEmpty) return nickname;
    return mobile;
  }

  HouseInfo? toMainHouse({String fallbackStreetCode = ''}) {
    if (mainProjectCode.isEmpty && mainHouseCode.isEmpty) return null;
    return HouseInfo(
      houseCode: mainHouseCode,
      houseName: mainHouseName,
      buildingCode: mainBuildingCode,
      buildingName: mainBuildingName,
      projectCode: mainProjectCode,
      projectName: mainProjectName,
      streetCode: mainStreetCode.isNotEmpty ? mainStreetCode : fallbackStreetCode,
    );
  }
}

/// §5.1 `GET /p/chaos/snare/api/zhuzher/project/houses/{projectCode}`.
class HouseDto {
  final String userId;
  final String houseCode;
  final String houseName;
  final String projectCode;
  final String projectName;
  final String buildingCode;
  final String buildingName;

  const HouseDto({
    required this.userId,
    required this.houseCode,
    required this.houseName,
    required this.projectCode,
    required this.projectName,
    required this.buildingCode,
    required this.buildingName,
  });

  factory HouseDto.fromJson(Map<String, dynamic> json) {
    return HouseDto(
      userId: (json['userId'] ?? '').toString(),
      houseCode: (json['houseCode'] ?? '').toString(),
      houseName: (json['houseName'] ?? '').toString(),
      projectCode: (json['projectCode'] ?? '').toString(),
      projectName: (json['projectName'] ?? '').toString(),
      buildingCode: (json['buildingCode'] ?? '').toString(),
      buildingName: (json['buildingName'] ?? '').toString(),
    );
  }

  HouseInfo toDomain({String streetCode = ''}) {
    return HouseInfo(
      houseCode: houseCode,
      houseName: houseName,
      buildingCode: buildingCode,
      buildingName: buildingName,
      projectCode: projectCode,
      projectName: projectName,
      streetCode: streetCode,
    );
  }
}

/// §4.1 & §5.1 `POST /p/chaos/spass/api/open/v2/devices` Easygo device item.
class EasygoDeviceDto {
  final String deviceId;
  final String deviceCode;
  final String deviceName;
  final String deviceType;
  final String deviceModel;
  final int bluetooth;
  final int remoteOpen;
  final int onlineStatus;
  final String? houseCode;
  final String? buildingCode;
  final String? projectCode;

  const EasygoDeviceDto({
    required this.deviceId,
    required this.deviceCode,
    required this.deviceName,
    required this.deviceType,
    required this.deviceModel,
    required this.bluetooth,
    required this.remoteOpen,
    required this.onlineStatus,
    this.houseCode,
    this.buildingCode,
    this.projectCode,
  });

  factory EasygoDeviceDto.fromJson(Map<String, dynamic> json) {
    return EasygoDeviceDto(
      deviceId: (json['deviceId'] ?? '').toString(),
      deviceCode: (json['deviceCode'] ?? '').toString(),
      deviceName: (json['deviceName'] ?? '').toString(),
      deviceType: (json['deviceType'] ?? '').toString(),
      deviceModel: (json['deviceModel'] ?? '').toString(),
      bluetooth: _parseInt(json['bluetooth'], fallback: -1),
      remoteOpen: _parseInt(json['remoteOpen'], fallback: 0),
      onlineStatus: _parseInt(json['onlineStatus'], fallback: 1),
      houseCode: json['houseCode']?.toString(),
      buildingCode: json['buildingCode']?.toString(),
      projectCode: json['projectCode']?.toString(),
    );
  }

  AccessDevice toDomain({
    required HouseInfo currentHouse,
    bool isFavorite = false,
  }) {
    final key = 'easygo:${deviceCode.isNotEmpty ? deviceCode : deviceId}';
    return AccessDevice(
      uniqueKey: key,
      id: deviceId,
      code: deviceCode,
      name: deviceName,
      deviceType: deviceType,
      deviceModel: deviceModel,
      vendor: DeviceVendorType.easygo,
      supportsBluetooth: bluetooth == 1,
      supportsRemote: remoteOpen == 1,
      isOnline: onlineStatus == 1,
      houseCode: houseCode ?? currentHouse.houseCode,
      buildingCode: buildingCode ?? currentHouse.buildingCode,
      projectCode: projectCode ?? currentHouse.projectCode,
      isFavorite: isFavorite,
    );
  }
}

/// §4.1 & §6.6 Wanrui (`WR`) / ACS device item from `getAuthList`.
class WrDeviceDto {
  final String devId;
  final String devName;
  final String? devPwd;
  final String openType;
  final String? devType;

  const WrDeviceDto({
    required this.devId,
    required this.devName,
    this.devPwd,
    this.openType = '3',
    this.devType,
  });

  factory WrDeviceDto.fromJson(Map<String, dynamic> json) {
    return WrDeviceDto(
      devId: (json['devId'] ?? json['id'] ?? '').toString(),
      devName: (json['devName'] ?? '万睿门禁').toString(),
      devPwd: json['devPwd']?.toString() ?? json['pwd']?.toString(),
      openType: (json['openType'] ?? '3').toString(),
      devType: json['devType']?.toString(),
    );
  }

  AccessDevice toDomain({
    required HouseInfo currentHouse,
    bool isFavorite = false,
  }) {
    // openType: 1=纯蓝牙, 2=纯远程, 3=双通道, 4=蓝牙广播/仅蓝牙
    final supportsBle = openType == '1' || openType == '3' || openType == '4';
    final supportsNet = openType == '2' || openType == '3';
    return AccessDevice(
      uniqueKey: 'wr:$devId',
      id: devId,
      code: devId,
      name: devName,
      deviceType: '万睿',
      deviceModel: devType ?? '',
      vendor: DeviceVendorType.wanrui,
      supportsBluetooth: supportsBle,
      supportsRemote: supportsNet,
      isOnline: true,
      houseCode: currentHouse.houseCode,
      buildingCode: currentHouse.buildingCode,
      projectCode: currentHouse.projectCode,
      wrOpenType: openType,
      wrDevPwd: devPwd,
      isFavorite: isFavorite,
    );
  }
}

/// §4.1 & §5.5 Yunding (`YD`) device item.
class YdDeviceDto {
  final String uuid;
  final String name;

  const YdDeviceDto({
    required this.uuid,
    required this.name,
  });

  factory YdDeviceDto.fromJson(Map<String, dynamic> json) {
    return YdDeviceDto(
      uuid: (json['uuid'] ?? json['device_id'] ?? json['code'] ?? '').toString(),
      name: (json['name'] ?? json['device_name'] ?? '云丁门禁').toString(),
    );
  }

  AccessDevice toDomain({
    required HouseInfo currentHouse,
    bool isFavorite = false,
  }) {
    return AccessDevice(
      uniqueKey: 'yd:$uuid',
      id: uuid,
      code: uuid,
      name: name,
      deviceType: '云丁',
      vendor: DeviceVendorType.yunding,
      supportsBluetooth: false,
      supportsRemote: true,
      isOnline: true,
      houseCode: currentHouse.houseCode,
      buildingCode: currentHouse.buildingCode,
      projectCode: currentHouse.projectCode,
      isFavorite: isFavorite,
    );
  }
}

/// §5.3 `OpenInfoData` returned by `POST /p/chaos/spass/api/open/v2/generate/info`.
class OpenInfoDto {
  final String enclosureStr;
  final String expireTime;
  final String host;
  final String ryxHouseCode;
  final String ryxUserId;
  final String salt;
  final String version;
  final String userType;

  const OpenInfoDto({
    required this.enclosureStr,
    required this.expireTime,
    required this.host,
    required this.ryxHouseCode,
    required this.ryxUserId,
    required this.salt,
    required this.version,
    required this.userType,
  });

  factory OpenInfoDto.fromJson(Map<String, dynamic> json) {
    return OpenInfoDto(
      enclosureStr: (json['enclosureStr'] ?? '').toString(),
      expireTime: (json['expireTime'] ?? json['expireDate'] ?? '').toString(),
      host: (json['host'] ?? '').toString(),
      ryxHouseCode: (json['ryxHouseCode'] ?? '').toString(),
      ryxUserId: (json['ryxUserId'] ?? '').toString(),
      salt: (json['salt'] ?? '').toString(),
      version: (json['version'] ?? '').toString(),
      userType: (json['userType'] ?? '').toString(),
    );
  }

  String computeEncryptInfo() {
    return ZhuzherCrypto.generateEncryptInfo(
      userType: userType,
      ryxUserId: ryxUserId,
      enclosureStr: enclosureStr,
      expireTime: expireTime,
      version: version,
      salt: salt,
    );
  }
}

/// §5.8 `YmtResponseNew` returned by `GET /p/chaos/chaos/api/ymt/v1/user`.
class YmtQrDto {
  final int serverTime;
  final String uid;
  final String ymtCode;
  final String openDoorCode;
  final String passcode;
  final int passcodeExpireTime;

  const YmtQrDto({
    required this.serverTime,
    required this.uid,
    required this.ymtCode,
    required this.openDoorCode,
    required this.passcode,
    required this.passcodeExpireTime,
  });

  factory YmtQrDto.fromJson(Map<String, dynamic> json) {
    return YmtQrDto(
      serverTime: _parseInt(json['server_time']),
      uid: (json['uid'] ?? '').toString(),
      ymtCode: (json['ymt_code'] ?? '').toString(),
      openDoorCode: (json['open_door_code'] ?? json['ymt_code'] ?? '').toString(),
      passcode: (json['passcode'] ?? '').toString(),
      passcodeExpireTime: _parseInt(json['passcode_expire_time']),
    );
  }
}

/// §5.1 & §5.8 `GET /p/chaos/flowersea/app/config?type=podConfig`.
class PodConfigDto {
  final int modeType;
  final List<String> modes;
  final int interactive;

  const PodConfigDto({
    this.modeType = 1,
    this.modes = const ['RUIYIXING', 'QR_CODE_V1'],
    this.interactive = 1,
  });

  factory PodConfigDto.fromJson(Map<String, dynamic> json) {
    final podMap = json['podConfig'] is Map<String, dynamic>
        ? json['podConfig'] as Map<String, dynamic>
        : json;
    final rawModes = podMap['modes'];
    final modesList = rawModes is List
        ? rawModes.map((e) => e.toString()).toList()
        : <String>['RUIYIXING', 'QR_CODE_V1'];
    return PodConfigDto(
      modeType: _parseInt(podMap['modeType'], fallback: 1),
      modes: modesList,
      interactive: _parseInt(podMap['interactive'], fallback: 1),
    );
  }

  bool get hasQrCode => modes.contains('QR_CODE') || modes.contains('QR_CODE_V1');
  bool get usesNewEncryptInfoQr => modes.contains('QR_CODE');
}

int _parseInt(Object? value, {int fallback = 0}) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value) ?? fallback;
  return fallback;
}
