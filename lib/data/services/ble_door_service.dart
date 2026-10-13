import 'dart:async';
import 'dart:typed_data';

import 'package:universal_ble/universal_ble.dart';

import '../../domain/models/access_device.dart';
import '../crypto/zhuzher_crypto.dart';

class BleException implements Exception {
  final int code;
  final String message;

  const BleException(this.code, this.message);

  @override
  String toString() => '$message ($code)';
}

/// §6 Clean-room implementation of `NewBlueTooth` BLE scanning and GATT door opening.
class BleDoorService {
  // §6.2 GATT UUID constants
  static const String uuidService1 = '0000ffe0-0000-1000-8000-00805f9b34fb';
  static const String uuidNotifyJs = '0000ffe8-0000-1000-8000-00805f9b34fb';
  static const String uuidWriteJs = '0000ffe7-0000-1000-8000-00805f9b34fb';
  static const String uuidPuyun = '0000ffe1-0000-1000-8000-00805f9b34fb';
  static const String uuidNotifySr = '00001002-0000-1000-8000-00805f9b34fb';
  static const String uuidWriteSr = '00001001-0000-1000-8000-00805f9b34fb';
  static const String uuidNotifyXm = '0000878b-0000-1000-8000-00805f9b34fb';
  static const String uuidWriteXm = '0000878c-0000-1000-8000-00805f9b34fb';

  // §6.1 Timeouts
  static const Duration scanTimeout = Duration(milliseconds: 2000);
  static const Duration connectTimeout = Duration(milliseconds: 5000);
  static const Duration writeTimeout = Duration(milliseconds: 4000);

  final Map<String, DiscoveredBlePeripheral> _discoveredByRemoteId = {};
  final StreamController<List<DiscoveredBlePeripheral>> _discoveredController =
      StreamController<List<DiscoveredBlePeripheral>>.broadcast();
  final StreamController<bool> _scanningController =
      StreamController<bool>.broadcast();

  StreamSubscription<BleDevice>? _scanSub;
  Timer? _scanStopTimer;
  bool _isScanning = false;

  Stream<List<DiscoveredBlePeripheral>> get discoveredPeripheralsStream =>
      _discoveredController.stream;

  Stream<bool> get isScanningStream => _scanningController.stream;

  bool get isScanning => _isScanning;

  List<DiscoveredBlePeripheral> get discoveredPeripherals {
    final list = _discoveredByRemoteId.values.toList()
      ..sort((a, b) => b.rssi.compareTo(a.rssi));
    return list;
  }

  /// Starts a BLE scan immediately, filtering candidate door devices per §6.1.
  Future<void> startScan({
    Duration timeout = const Duration(seconds: 6),
    bool clearPrevious = false,
  }) async {
    if (clearPrevious) {
      _discoveredByRemoteId.clear();
      _discoveredController.add(const []);
    }

    try {
      final availability = await UniversalBle.getBluetoothAvailabilityState();
      if (availability == AvailabilityState.unsupported ||
          availability == AvailabilityState.poweredOff ||
          availability == AvailabilityState.unauthorized) {
        _setScanning(false);
        return;
      }

      await _scanSub?.cancel();
      _scanStopTimer?.cancel();

      _scanSub = UniversalBle.scanStream.listen((device) {
        final now = DateTime.now();
        final advName = _resolveAdvertisedName(device);
        final rssi = device.rssi ?? -127;
        if (!ZhuzherCrypto.isCandidateBleDevice(
          advertisedName: advName,
          rssi: rssi,
        )) {
          return;
        }
        _discoveredByRemoteId[device.deviceId] = DiscoveredBlePeripheral(
          remoteId: device.deviceId,
          advertisedName: advName,
          rssi: rssi,
          seenAt: now,
        );
        if (!_discoveredController.isClosed) {
          _discoveredController.add(discoveredPeripherals);
        }
      }, onError: (_) => _setScanning(false));

      _setScanning(true);
      await UniversalBle.startScan(
        platformConfig: PlatformConfig(
          android: AndroidOptions(
            requestLocationPermission: false,
            scanMode: AndroidScanMode.lowLatency,
            callbackType: const [AndroidScanCallbackType.allMatches],
            legacy: true,
          ),
        ),
      );
      _scanStopTimer = Timer(timeout, () => unawaited(stopScan()));
    } catch (_) {
      _setScanning(false);
    }
  }

  Future<void> stopScan() async {
    _scanStopTimer?.cancel();
    _scanStopTimer = null;
    try {
      await UniversalBle.stopScan();
    } catch (_) {}
    await _scanSub?.cancel();
    _scanSub = null;
    _setScanning(false);
  }

  void _setScanning(bool value) {
    if (_isScanning != value) {
      _isScanning = value;
      if (!_scanningController.isClosed) {
        _scanningController.add(value);
      }
    }
  }

  String _resolveAdvertisedName(BleDevice device) {
    final name = device.name?.trim() ?? '';
    if (name.isNotEmpty) return name;
    return device.rawName?.trim() ?? '';
  }

  /// §6.1 Finds the best matching peripheral (sorted by descending RSSI) for a target `devId`.
  DiscoveredBlePeripheral? findBestMatchForDevice(String devId) {
    final matches = discoveredPeripherals
        .where(
          (p) => ZhuzherCrypto.isMatchBleDevice(
            advertisedName: p.advertisedName,
            devId: devId,
          ),
        )
        .toList();
    if (matches.isEmpty) return null;
    matches.sort((a, b) => b.rssi.compareTo(a.rssi));
    return matches.first;
  }

  /// §6.1–§6.5 Executes BLE P2P or broadcast door opening.
  Future<String> openDoorByBle({
    required String devId,
    required String projectCode,
    required String buildingCode,
    required String propertyCode,
    required String account,
    String? encryptInfo,
    String? devicePwd,
    bool broadcastOpenAll = false,
  }) async {
    final availability = await UniversalBle.getBluetoothAvailabilityState();
    if (availability == AvailabilityState.unsupported) {
      throw const BleException(40008, '当前设备不支持蓝牙低功耗 (BLE)');
    }
    if (availability != AvailabilityState.poweredOn) {
      throw const BleException(40008, '请先开启系统蓝牙');
    }

    // Check existing scan cache first; if empty or no match, run a 2000ms low-latency scan (§6.1)
    DiscoveredBlePeripheral? targetPeripheral = broadcastOpenAll
        ? null
        : findBestMatchForDevice(devId);

    if (targetPeripheral == null) {
      await startScan(timeout: scanTimeout);
      await Future<void>.delayed(scanTimeout);
      await stopScan();
    }

    if (broadcastOpenAll) {
      final allCandidates = discoveredPeripherals;
      if (allCandidates.isEmpty) {
        throw const BleException(10001, '附近未发现可连接的蓝牙门禁');
      }
      BleException? lastError;
      for (final candidate in allCandidates) {
        try {
          return await _connectAndWrite(
            peripheral: candidate,
            projectCode: projectCode,
            buildingCode: buildingCode,
            propertyCode: propertyCode,
            account: account,
            encryptInfo: encryptInfo,
            devicePwd: devicePwd,
          );
        } on BleException catch (e) {
          lastError = e;
        }
      }
      throw lastError ?? const BleException(30004, '蓝牙广播开门未响应');
    }

    targetPeripheral ??= findBestMatchForDevice(devId);
    if (targetPeripheral == null) {
      throw const BleException(10001, '附近未扫描到该门禁蓝牙信号');
    }

    return _connectAndWrite(
      peripheral: targetPeripheral,
      projectCode: projectCode,
      buildingCode: buildingCode,
      propertyCode: propertyCode,
      account: account,
      encryptInfo: encryptInfo,
      devicePwd: devicePwd,
    );
  }

  Future<String> _connectAndWrite({
    required DiscoveredBlePeripheral peripheral,
    required String projectCode,
    required String buildingCode,
    required String propertyCode,
    required String account,
    String? encryptInfo,
    String? devicePwd,
  }) async {
    final endpoints = _resolveGattEndpointsAndPayload(
      advertisedName: peripheral.advertisedName,
      projectCode: projectCode,
      buildingCode: buildingCode,
      propertyCode: propertyCode,
      account: account,
      encryptInfo: encryptInfo,
      devicePwd: devicePwd,
    );

    StreamSubscription<Uint8List>? notifySub;
    try {
      await UniversalBle.connect(
        peripheral.remoteId,
        timeout: connectTimeout,
        autoConnect: false,
      );

      final services = await UniversalBle.discoverServices(
        peripheral.remoteId,
        timeout: connectTimeout,
      );
      ({String serviceUuid, BleCharacteristic characteristic})? notifyEndpoint;
      ({String serviceUuid, BleCharacteristic characteristic})? writeEndpoint;

      for (final service in services) {
        for (final c in service.characteristics) {
          if (BleUuidParser.compareStrings(c.uuid, endpoints.notifyUuid)) {
            notifyEndpoint = (serviceUuid: service.uuid, characteristic: c);
          }
          if (BleUuidParser.compareStrings(c.uuid, endpoints.writeUuid)) {
            writeEndpoint = (serviceUuid: service.uuid, characteristic: c);
          }
        }
      }

      if (writeEndpoint == null) {
        throw const BleException(30003, '未找到门禁蓝牙写入特征值');
      }

      final completer = Completer<({bool isSuccess, String message})>();

      if (notifyEndpoint != null) {
        final notifyChar = notifyEndpoint.characteristic;
        notifySub =
            UniversalBle.characteristicValueStream(
              peripheral.remoteId,
              notifyChar.uuid,
            ).listen((bytes) {
              if (bytes.isNotEmpty && !completer.isCompleted) {
                completer.complete(ZhuzherCrypto.parseBleNotification(bytes));
              }
            });
        if (notifyChar.properties.contains(CharacteristicProperty.notify)) {
          await UniversalBle.subscribeNotifications(
            peripheral.remoteId,
            notifyEndpoint.serviceUuid,
            notifyChar.uuid,
            timeout: connectTimeout,
          );
        } else if (notifyChar.properties.contains(
          CharacteristicProperty.indicate,
        )) {
          await UniversalBle.subscribeIndications(
            peripheral.remoteId,
            notifyEndpoint.serviceUuid,
            notifyChar.uuid,
            timeout: connectTimeout,
          );
        } else {
          await notifySub.cancel();
          notifySub = null;
          notifyEndpoint = null;
        }
      }

      // §6.2 Split frame into 20-byte chunks and write sequentially
      final chunks = ZhuzherCrypto.chunkBlePayload(
        endpoints.frame,
        chunkSize: 20,
      );
      final writeChar = writeEndpoint.characteristic;
      final withoutResponse =
          writeChar.properties.contains(
            CharacteristicProperty.writeWithoutResponse,
          ) &&
          !writeChar.properties.contains(CharacteristicProperty.write);
      for (final chunk in chunks) {
        await UniversalBle.write(
          peripheral.remoteId,
          writeEndpoint.serviceUuid,
          writeChar.uuid,
          chunk,
          withoutResponse: withoutResponse,
          timeout: writeTimeout,
        );
      }

      if (notifyEndpoint == null) {
        return '蓝牙指令已发送';
      }

      final notificationResult = await completer.future.timeout(
        writeTimeout,
        onTimeout: () => (isSuccess: true, message: '蓝牙指令已写入'),
      );

      if (!notificationResult.isSuccess) {
        throw BleException(30006, notificationResult.message);
      }
      return notificationResult.message;
    } on TimeoutException {
      throw const BleException(30005, '蓝牙连接或写入超时');
    } finally {
      await notifySub?.cancel();
      try {
        await UniversalBle.disconnect(
          peripheral.remoteId,
          timeout: connectTimeout,
        );
      } catch (_) {}
    }
  }

  /// §6.3 & §6.4 Resolves vendor notify/write UUIDs and constructs the frame bytes.
  ({String notifyUuid, String writeUuid, Uint8List frame})
  _resolveGattEndpointsAndPayload({
    required String advertisedName,
    required String projectCode,
    required String buildingCode,
    required String propertyCode,
    required String account,
    String? encryptInfo,
    String? devicePwd,
  }) {
    final upper = advertisedName.toUpperCase();
    final seconds = DateTime.now().second;

    if (upper.startsWith('VRD')) {
      if (devicePwd == null || devicePwd.isEmpty) {
        throw const BleException(30002, '缺少 VRD 蓝牙设备密钥 (ac0164)');
      }
      return (
        notifyUuid: uuidPuyun,
        writeUuid: uuidPuyun,
        frame: ZhuzherCrypto.buildVrdBleFrame(devicePwd),
      );
    }

    if (upper.startsWith('VD')) {
      final raw = ZhuzherCrypto.buildVdRawPayload(projectCode: projectCode);
      return (
        notifyUuid: uuidPuyun,
        writeUuid: uuidPuyun,
        frame: ZhuzherCrypto.buildStandardBleFrame(
          rawPayload: raw,
          seconds: seconds,
          shiftCharacters: true,
        ),
      );
    }

    if (upper.startsWith('XM')) {
      if (devicePwd == null || devicePwd.isEmpty) {
        throw const BleException(30002, '缺少 XM 蓝牙设备密钥 (ac0164)');
      }
      return (
        notifyUuid: uuidNotifyXm,
        writeUuid: uuidWriteXm,
        frame: ZhuzherCrypto.decodeXmSrDeviceKey(devicePwd),
      );
    }

    if (upper.startsWith('SR') || upper.startsWith('GEM')) {
      if (upper.startsWith('SR') && (devicePwd == null || devicePwd.isEmpty)) {
        throw const BleException(30002, '缺少 SR 蓝牙设备密钥 (ac0164)');
      }
      final frame = (devicePwd != null && devicePwd.isNotEmpty)
          ? ZhuzherCrypto.decodeXmSrDeviceKey(devicePwd)
          : Uint8List(0);
      return (notifyUuid: uuidNotifySr, writeUuid: uuidWriteSr, frame: frame);
    }

    if (upper.startsWith('VK')) {
      if (encryptInfo == null || encryptInfo.isEmpty) {
        throw const BleException(30002, '缺少 VK 门禁加密信息');
      }
      return (
        notifyUuid: uuidNotifyJs,
        writeUuid: uuidWriteJs,
        frame: ZhuzherCrypto.buildStandardBleFrame(
          rawPayload: encryptInfo,
          seconds: seconds,
          shiftCharacters: false,
        ),
      );
    }

    // Default / `JS` (Jieshun) branch
    final raw = ZhuzherCrypto.buildJsRawPayload(
      projectCode: projectCode,
      buildingCode: buildingCode,
      propertyCode: propertyCode,
      account: account,
    );
    return (
      notifyUuid: uuidNotifyJs,
      writeUuid: uuidWriteJs,
      frame: ZhuzherCrypto.buildStandardBleFrame(
        rawPayload: raw,
        seconds: seconds,
        shiftCharacters: true,
      ),
    );
  }

  void dispose() {
    _scanStopTimer?.cancel();
    _scanSub?.cancel();
    _discoveredController.close();
    _scanningController.close();
  }
}
