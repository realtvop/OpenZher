enum DeviceVendorType {
  easygo,
  wanrui,
  yunding,
}

class DiscoveredBlePeripheral {
  final String remoteId;
  final String advertisedName;
  final int rssi;
  final DateTime seenAt;

  const DiscoveredBlePeripheral({
    required this.remoteId,
    required this.advertisedName,
    required this.rssi,
    required this.seenAt,
  });
}

class AccessDevice {
  /// Stable unique key used for deduplication and favorites persistence.
  final String uniqueKey;
  final String id;
  final String code;
  final String name;
  final String deviceType;
  final String deviceModel;
  final DeviceVendorType vendor;
  final bool supportsBluetooth;
  final bool supportsRemote;
  final bool isOnline;
  final String? houseCode;
  final String? buildingCode;
  final String? projectCode;
  final String? wrOpenType;
  final String? wrDevPwd;
  final bool isFavorite;
  final DiscoveredBlePeripheral? matchedBlePeripheral;

  const AccessDevice({
    required this.uniqueKey,
    required this.id,
    required this.code,
    required this.name,
    this.deviceType = '',
    this.deviceModel = '',
    required this.vendor,
    required this.supportsBluetooth,
    required this.supportsRemote,
    this.isOnline = true,
    this.houseCode,
    this.buildingCode,
    this.projectCode,
    this.wrOpenType,
    this.wrDevPwd,
    this.isFavorite = false,
    this.matchedBlePeripheral,
  });

  bool get isBleNearby => matchedBlePeripheral != null;

  String get vendorLabel {
    return switch (vendor) {
      DeviceVendorType.easygo => deviceType.isNotEmpty ? deviceType : '睿开',
      DeviceVendorType.wanrui => '万睿门禁',
      DeviceVendorType.yunding => '云丁门禁',
    };
  }

  AccessDevice copyWith({
    bool? isFavorite,
    DiscoveredBlePeripheral? matchedBlePeripheral,
    bool clearBlePeripheral = false,
  }) {
    return AccessDevice(
      uniqueKey: uniqueKey,
      id: id,
      code: code,
      name: name,
      deviceType: deviceType,
      deviceModel: deviceModel,
      vendor: vendor,
      supportsBluetooth: supportsBluetooth,
      supportsRemote: supportsRemote,
      isOnline: isOnline,
      houseCode: houseCode,
      buildingCode: buildingCode,
      projectCode: projectCode,
      wrOpenType: wrOpenType,
      wrDevPwd: wrDevPwd,
      isFavorite: isFavorite ?? this.isFavorite,
      matchedBlePeripheral: clearBlePeripheral
          ? null
          : (matchedBlePeripheral ?? this.matchedBlePeripheral),
    );
  }
}
