import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pointycastle/export.dart';

/// Clean-room cryptographic and protocol utilities based on 住这儿 6.0.22 specification.
class ZhuzherCrypto {
  ZhuzherCrypto._();

  // §2.1 Mobile AES-256-CBC constants
  static const String mobileAesKey = 'wgZ5ht7SUzXhuHa42QFEJ34JdzpCbGcR';
  static const String mobileAesIv = 'wgZ5ht7SUzXhuHa4';

  // §1.2 Version constants
  static const String appVersionName = '6.0.22';
  static const String appVersionCode = '20260130';
  static const String platformName = 'Android';

  // §2.5 OAuth refresh constants
  static const String oauthClientKey = 'd0f42e4t0x3z3ung70flqcp1lf3h8nox';
  static const String oauthClientSecret = 'i3uu1u16d46m4e9txingtsncme8fm5gt';

  // §5.4 / §5.6 ACS constants
  static const String acsSignKey = '9d3e8cba94ff8e5497789d4de83bb13f';
  static const String acsAccessToken = 'd58cd6d071fb26ef8db45383bece64c6';
  static const String acsMchId = 'vk7ae91a4d5d514067a027452e444128e5';

  /// §2.1 Encrypts a phone number using AES-256-CBC with PKCS7 padding and returns Base64.
  /// Synthetic vector (invalid phone): `encryptMobile("10000000000") == "kNg9dP5gL9SxFY5889WpWw=="`
  static String encryptMobile(String phone) {
    final keyBytes = Uint8List.fromList(utf8.encode(mobileAesKey));
    final ivBytes = Uint8List.fromList(utf8.encode(mobileAesIv));
    final inputBytes = Uint8List.fromList(utf8.encode(phone));

    final paddedCipher = PaddedBlockCipherImpl(
      PKCS7Padding(),
      CBCBlockCipher(AESEngine()),
    )..init(
        true,
        PaddedBlockCipherParameters<ParametersWithIV<KeyParameter>, Null>(
          ParametersWithIV<KeyParameter>(KeyParameter(keyBytes), ivBytes),
          null,
        ),
      );

    final encrypted = paddedCipher.process(inputBytes);
    return base64.encode(encrypted);
  }

  /// Lowercase MD5 hex digest of a UTF-8 string.
  static String md5Hex(String input) {
    return md5.convert(utf8.encode(input)).toString().toLowerCase();
  }

  /// §1.2 Device report `X-Sign` calculation (`request_device_encrypt: true`).
  static String computeDeviceSign({
    required String deviceId,
    required String timestampMs,
    String versionCode = appVersionCode,
  }) {
    final raw = '$platformName$deviceId$versionCode$timestampMs';
    return md5Hex(raw).toUpperCase();
  }

  /// §5.6 ACS request signature: `md5Hex(Base64(jsonBody) + key + timestampSec)`.
  static String computeAcsSign({
    required String jsonBody,
    required int timestampSec,
    String key = acsSignKey,
  }) {
    final b64 = jsonBody.isEmpty ? '' : base64.encode(utf8.encode(jsonBody));
    return md5Hex('$b64$key$timestampSec');
  }

  /// §5.3 Generates `encryptInfo` from `OpenInfoData` fields for VK BLE & new QR code.
  static String generateEncryptInfo({
    required String userType,
    required String ryxUserId,
    required String enclosureStr,
    required String expireTime,
    required String version,
    required String salt,
  }) {
    final originalInfo =
        'F=1$userType&U=$ryxUserId&S=$enclosureStr&T=$expireTime&V=$version&$salt'
            .toUpperCase();
    final digest = md5Hex(originalInfo).toUpperCase();
    final p = digest.substring(digest.length - 4);
    final finalStr = '${originalInfo}P=$p'.toUpperCase();

    final codeUnits = List<int>.generate(
      finalStr.length,
      (i) => finalStr.codeUnitAt(i) + (i % 20) + 6,
    );
    return String.fromCharCodes(codeUnits);
  }

  /// §6.1 Java `String.hashCode()` (32-bit signed integer).
  static int javaStringHashCode(String value) {
    var hash = 0;
    for (var i = 0; i < value.length; i++) {
      hash = ((31 * hash) + value.codeUnitAt(i)).toSigned(32);
    }
    return hash;
  }

  /// §6.1 Java `Integer.toHexString(hashCode)` padded with leading zeros to 8 chars.
  static String javaHashCodeHex8(String value) {
    final hash = javaStringHashCode(value);
    final unsigned = hash & 0xFFFFFFFF;
    return unsigned.toRadixString(16).padLeft(8, '0').toLowerCase();
  }

  /// §6.1 Checks if an advertised BLE device name is a valid Zhuzher door candidate.
  static bool isCandidateBleDevice({
    required String advertisedName,
    required int rssi,
  }) {
    if (advertisedName.isEmpty) return false;
    final upper = advertisedName.toUpperCase();
    if (upper.startsWith('JS') || upper.startsWith('VK')) {
      return true;
    }
    if (upper.startsWith('VD') ||
        upper.startsWith('VRD') ||
        upper.startsWith('XM') ||
        upper.startsWith('SR') ||
        upper.startsWith('GEM')) {
      return rssi >= -85;
    }
    return false;
  }

  /// §6.1 Checks whether an advertised BLE name matches a given `devId` / `deviceCode`.
  static bool isMatchBleDevice({
    required String advertisedName,
    required String devId,
  }) {
    if (advertisedName.isEmpty || devId.isEmpty) return false;
    final advUpper = advertisedName.trim().toUpperCase();
    final idTrimmed = devId.trim();

    if (idTrimmed.startsWith('virtual_dev') || idTrimmed.startsWith('JS')) {
      if (advUpper == 'JSST-BLE-ACS') return true;
    }
    if (advUpper == idTrimmed.toUpperCase()) {
      return true;
    }
    if (idTrimmed.toUpperCase().startsWith('RX') &&
        advUpper == 'JS-${idTrimmed.toUpperCase()}') {
      return true;
    }
    final hex8 = javaHashCodeHex8(idTrimmed).toUpperCase();
    if (advUpper == 'JS-$hex8' || advUpper == 'VK-$hex8') {
      return true;
    }
    return false;
  }

  /// §6.4 Builds the 6-arg Jieshun (`JS`) send string before frame encryption.
  static String buildJsRawPayload({
    required String projectCode,
    required String buildingCode,
    String buildingName = '',
    required String propertyCode,
    String roomName = '',
    required String account,
  }) {
    return '$projectCode,$buildingCode,$buildingName,$propertyCode,$roomName,$account';
  }

  /// §6.4 Builds the 4-arg Puyun (`VD`) send string before frame encryption.
  static String buildVdRawPayload({
    required String projectCode,
  }) {
    return '$projectCode,,,';
  }

  /// §6.4 Builds the standard `[0x80, seconds, 0x01, len, payload...]` BLE frame.
  static Uint8List buildStandardBleFrame({
    required String rawPayload,
    required int seconds,
    bool shiftCharacters = true,
  }) {
    final sec = seconds & 0xFF;
    final payloadBytes = Uint8List(rawPayload.length);
    for (var i = 0; i < rawPayload.length; i++) {
      final code = rawPayload.codeUnitAt(i);
      payloadBytes[i] = shiftCharacters ? ((code + i + sec) & 0xFF) : (code & 0xFF);
    }
    final frame = Uint8List(4 + payloadBytes.length);
    frame[0] = 0x80;
    frame[1] = sec;
    frame[2] = 0x01;
    frame[3] = payloadBytes.length & 0xFF;
    frame.setRange(4, frame.length, payloadBytes);
    return frame;
  }

  /// §6.4 Builds the `VRD` BLE frame: `[0xAA, 0x03, len, data..., 0x01, 0x01, 0xBB]`.
  static Uint8List buildVrdBleFrame(String base64Pwd) {
    final decodedStr = utf8.decode(base64.decode(base64Pwd)).trim();
    final k = int.parse(decodedStr);
    var hex = k.toRadixString(16);
    if (k < 256 && hex.length < 2) {
      hex = '0$hex';
    }
    if (hex.length.isOdd) {
      hex = '0$hex';
    }
    final dataBytes = hexToBytes(hex);
    return Uint8List.fromList([
      0xAA,
      0x03,
      dataBytes.length & 0xFF,
      ...dataBytes,
      0x01,
      0x01,
      0xBB,
    ]);
  }

  /// §6.3 Decodes XM/SR device key: `hexToBytes(utf8(base64Decode(pwd)))`.
  static Uint8List decodeXmSrDeviceKey(String base64Pwd) {
    final hexStr = utf8.decode(base64.decode(base64Pwd)).trim();
    return hexToBytes(hexStr);
  }

  /// Splits a BLE frame into 20-byte chunks for GATT write (§6.2).
  static List<Uint8List> chunkBlePayload(Uint8List frame, {int chunkSize = 20}) {
    final chunks = <Uint8List>[];
    for (var offset = 0; offset < frame.length; offset += chunkSize) {
      final end = (offset + chunkSize < frame.length) ? offset + chunkSize : frame.length;
      chunks.add(Uint8List.sublistView(frame, offset, end));
    }
    return chunks;
  }

  /// §6.5 Parses GATT notification bytes and returns `(isSuccess, message)`.
  static ({bool isSuccess, String message}) parseBleNotification(List<int> bytes) {
    if (bytes.isEmpty) {
      return (isSuccess: false, message: '蓝牙返回空通知 (30007)');
    }
    final hex = bytesToHex(bytes).toLowerCase();

    if (hex.contains('44bb') || hex == 'ac01c8') {
      return (isSuccess: true, message: '蓝牙开门成功');
    }

    if (hex.contains('aa') && hex.contains('bb')) {
      final aaIndex = bytes.indexOf(0xAA);
      if (aaIndex != -1 && aaIndex + 3 < bytes.length) {
        final command = bytes[aaIndex + 1];
        final status = bytes[aaIndex + 3];
        if ((command == 0x01 || command == 0x03 || command == 0x81 || command == 0x83) &&
            status == 0x01) {
          return (isSuccess: true, message: '蓝牙开门成功');
        }
        if (status == 0x02) {
          return (isSuccess: false, message: '睿开开门权限错误');
        }
      }
      return (isSuccess: false, message: '蓝牙开门失败');
    }

    // Jieshun ASCII CMDSERVER_FLAG check where byte[6] == 0
    if (bytes.length > 6 && bytes[6] == 0) {
      final ascii = String.fromCharCodes(bytes.map((b) => b & 0x7F));
      if (ascii.contains('CMDSERVER') || ascii.contains('JS')) {
        return (isSuccess: true, message: '蓝牙开门成功');
      }
    }

    if (hex.contains('ac') || hex.contains('bb')) {
      return (isSuccess: false, message: '门禁拒绝开门请求 ($hex)');
    }

    return (isSuccess: false, message: '未知蓝牙响应 ($hex)');
  }

  static Uint8List hexToBytes(String hex) {
    final cleaned = hex.replaceAll(RegExp(r'\s+'), '');
    final length = cleaned.length ~/ 2;
    final result = Uint8List(length);
    for (var i = 0; i < length; i++) {
      result[i] = int.parse(cleaned.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return result;
  }

  static String bytesToHex(List<int> bytes) {
    final buffer = StringBuffer();
    for (final b in bytes) {
      buffer.write((b & 0xFF).toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }
}
