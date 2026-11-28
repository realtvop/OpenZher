import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

import '../crypto/zhuzher_crypto.dart';
import '../models/api_models.dart';
import 'device_info_service.dart';
import 'local_storage_service.dart';

class ZhuzherApiClient {
  static const String apiBaseUrl = 'https://api.5th.zone';
  static const String chaosBaseUrl = 'https://api.5th.zone/p/chaos';
  static const String acsBaseUrl = 'https://acs.vankeservice.com/acs-app-api';

  static const Duration requestTimeout = Duration(seconds: 12);

  final http.Client _httpClient;
  final LocalStorageService _storage;
  final Future<DeviceInfo> Function() _deviceInfoLoader;
  DeviceInfo? _localDeviceInfo;
  late final Future<DeviceInfo> _localDeviceInfoFuture = Future.sync(
    _deviceInfoLoader,
  ).then((info) => _localDeviceInfo = info);
  late final Map<String, Map<String, String>> _cookieJar;

  ZhuzherApiClient({
    required LocalStorageService storage,
    DeviceInfo? deviceInfo,
    Future<DeviceInfo> Function()? deviceInfoLoader,
    http.Client? httpClient,
  }) : _storage = storage,
       _localDeviceInfo = deviceInfo,
       _deviceInfoLoader = deviceInfoLoader ?? DeviceInfoService.load,
       _httpClient = httpClient ?? http.Client() {
    _cookieJar = _storage.loadCookies();
  }

  DeviceInfo get localDeviceInfo =>
      _localDeviceInfo ??
      const DeviceInfo(model: 'Unknown', osVersion: 'Unknown');

  Future<DeviceInfo> loadLocalDeviceInfo() async =>
      _localDeviceInfo ?? await _localDeviceInfoFuture;

  Future<(String, DeviceInfo)> _getDeviceIdentity() async {
    var profile = _storage.getSharedDeviceProfile();
    if (profile == null && _localDeviceInfo == null) {
      await loadLocalDeviceInfo();
      profile = _storage.getSharedDeviceProfile();
    }
    if (profile != null) {
      return (
        profile.deviceUuid,
        DeviceInfo(model: profile.model, osVersion: profile.osVersion),
      );
    }
    return (_storage.getOrCreateDeviceUuid(), localDeviceInfo);
  }

  void reloadCookiesFromStorage() {
    _cookieJar
      ..clear()
      ..addAll(_storage.loadCookies());
  }

  TokenDataDto? _getRequestToken() {
    final token = _storage.getTokenData();
    if (token != null &&
        token.accessToken.isNotEmpty &&
        token.expires <= DateTime.now().millisecondsSinceEpoch ~/ 1000) {
      throw const ApiException(code: 401, message: '登录会话已过期');
    }
    return token;
  }

  /// §1.2 Builds standard Zhuzher headers for a request.
  Future<Map<String, String>> _buildHeaders({
    required Uri uri,
    bool includeAuth = true,
    bool includeContentType = true,
    bool deviceEncryptSign = false,
    String? overrideProjectCode,
  }) async {
    final userId = includeAuth ? _getRequestToken()?.userId : null;
    final (deviceId, deviceInfo) = await _getDeviceIdentity();
    final timestampMs = DateTime.now().millisecondsSinceEpoch.toString();
    final projectCode = overrideProjectCode ?? _storage.getProjectCode();
    final streetCode = _storage.getStreetCode();

    final headers = <String, String>{
      'X-Platform': ZhuzherCrypto.platformName,
      'X-Version': ZhuzherCrypto.appVersionName,
      'X-API-Version': ZhuzherCrypto.appVersionCode,
      'X-Device-ID': deviceId,
      'X-Timestamp': timestampMs,
      'User-Agent': 'Zhuzher-${ZhuzherCrypto.platformName}-'
          '${ZhuzherCrypto.appVersionName}-${deviceInfo.model}-${deviceInfo.osVersion}',
      'Zhuzher-Project-Code': includeAuth ? projectCode : '',
    };

    if (includeContentType) {
      headers['Content-Type'] = 'application/json; charset=UTF-8';
    }

    if (includeAuth && streetCode.isNotEmpty) {
      headers['Zhuzher-Street-Code'] = streetCode;
    }

    if (includeAuth) {
      final token = _getRequestToken();
      if (userId != token?.userId) {
        throw const ApiException(code: 401, message: '登录会话已更改');
      }
      if (token != null && token.accessToken.isNotEmpty) {
        headers['Authorization'] = 'Bearer ${token.accessToken}';
      }
    }

    if (deviceEncryptSign) {
      headers['request_device_encrypt'] = 'true';
      headers['X-Sign'] = ZhuzherCrypto.computeDeviceSign(
        deviceId: deviceId,
        timestampMs: timestampMs,
      );
    }

    final hostCookies = _cookieJar[uri.host];
    if (hostCookies != null && hostCookies.isNotEmpty) {
      headers['Cookie'] =
          hostCookies.entries.map((e) => '${e.key}=${e.value}').join('; ');
    }

    return headers;
  }

  void _updateCookiesFromResponse(Uri uri, http.Response response) {
    final rawSetCookie = response.headers['set-cookie'];
    if (rawSetCookie == null || rawSetCookie.isEmpty) return;

    // Split multiple Set-Cookie values while ignoring commas inside Expires=Sun, 26-Apr-...
    final cookieParts = rawSetCookie.split(RegExp(r',(?=\s*[A-Za-z0-9_\-]+=)'));
    final hostMap = _cookieJar.putIfAbsent(uri.host, () => <String, String>{});

    for (final part in cookieParts) {
      final firstSegment = part.split(';').first.trim();
      final eqIndex = firstSegment.indexOf('=');
      if (eqIndex > 0) {
        final name = firstSegment.substring(0, eqIndex).trim();
        final value = firstSegment.substring(eqIndex + 1).trim();
        if (value.isEmpty) {
          hostMap.remove(name);
        } else {
          hostMap[name] = value;
        }
      }
    }
    _storage.saveCookies(_cookieJar);
  }

  Map<String, dynamic> _decodeResponseMap(http.Response response) {
    final bodyStr = utf8.decode(response.bodyBytes);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiException(
        code: response.statusCode,
        message: '网络请求失败 (HTTP ${response.statusCode})',
      );
    }
    final decoded = jsonDecode(bodyStr);
    if (decoded is Map<String, dynamic>) {
      return decoded;
    }
    throw const ApiException(code: -1, message: '响应格式异常');
  }

  dynamic _unwrapBaseResponse(http.Response response) {
    final map = _decodeResponseMap(response);
    final rawCode = map['code'];
    final code = rawCode is int
        ? rawCode
        : int.tryParse(rawCode?.toString() ?? '') ?? 200;
    if (code != 200 && code != 0) {
      final msg = (map['message'] ?? map['errMsg'] ?? '请求失败 ($code)').toString();
      final resMap =
          map['result'] is Map<String, dynamic> ? map['result'] as Map<String, dynamic> : null;
      throw ApiException(code: code, message: msg, rawResult: resMap);
    }
    return map['result'] ?? map['data'];
  }

  Future<http.Response> _get(
    Uri uri, {
    required Future<Map<String, String>> headers,
  }) async =>
      _httpClient.get(uri, headers: await headers).timeout(requestTimeout);

  Future<http.Response> _post(
    Uri uri, {
    required Future<Map<String, String>> headers,
    String? body,
  }) async => _httpClient
      .post(uri, headers: await headers, body: body)
      .timeout(requestTimeout);

  /// §2.2 Send SMS verification code.
  Future<void> sendSmsCode({
    required String phone,
    String service = 'login_user',
  }) async {
    final encryptedMobile = ZhuzherCrypto.encryptMobile(phone.trim());
    final uri = Uri.parse('$apiBaseUrl/linksail/api/captcha/sms/code');
    final body = jsonEncode({
      'mobile': encryptedMobile,
      'service': service,
    });
    final response = await _post(
      uri,
      headers: _buildHeaders(uri: uri, includeAuth: false),
      body: body,
    );
    _updateCookiesFromResponse(uri, response);
    _unwrapBaseResponse(response);
  }

  /// §2.3 Login with mobile number and SMS verification code.
  Future<TokenDataDto> loginWithMobile({
    required String phone,
    required String captcha,
  }) async {
    final encryptedMobile = ZhuzherCrypto.encryptMobile(phone.trim());
    final uri = Uri.parse('$apiBaseUrl/linksail/api/mobile/login');
    final body = jsonEncode({
      'mobile': encryptedMobile,
      'captcha': captcha.trim(),
    });
    final response = await _post(
      uri,
      headers: _buildHeaders(uri: uri, includeAuth: false),
      body: body,
    );
    _updateCookiesFromResponse(uri, response);
    final result = _unwrapBaseResponse(response);
    if (result is Map<String, dynamic>) {
      return TokenDataDto.fromJson(result);
    }
    throw const ApiException(code: -1, message: '登录响应缺少 Token 数据');
  }

  /// §2.4 Fetch legacy v1 Token using v3 Bearer token.
  Future<V1TokenDto> fetchV1Token() async {
    final uri = Uri.parse('$apiBaseUrl/p/v1token');
    final response = await _get(
      uri,
      headers: _buildHeaders(uri: uri, includeContentType: false),
    );
    _updateCookiesFromResponse(uri, response);
    final result = _unwrapBaseResponse(response);
    if (result is Map<String, dynamic>) {
      return V1TokenDto.fromJson(result);
    }
    throw const ApiException(code: -1, message: '获取 v1 Token 失败');
  }

  /// §2.5 Refresh v3 Token.
  Future<TokenDataDto> refreshAccessToken(String refreshToken) async {
    final uri = Uri.parse('$apiBaseUrl/auth/v3/external/oauth/accessToken');
    final body = jsonEncode({
      'clientKey': ZhuzherCrypto.oauthClientKey,
      'clientSecret': ZhuzherCrypto.oauthClientSecret,
      'grantType': 'refresh_token',
      'refreshToken': refreshToken,
    });
    final response = await _post(
      uri,
      headers: _buildHeaders(uri: uri, includeAuth: false),
      body: body,
    );
    _updateCookiesFromResponse(uri, response);
    final result = _unwrapBaseResponse(response);
    if (result is Map<String, dynamic>) {
      return TokenDataDto.fromJson(result);
    }
    throw const ApiException(code: -1, message: '刷新 Token 失败');
  }

  /// §2.6 Logout.
  Future<void> logout() async {
    final uri = Uri.parse('$apiBaseUrl/linksail/api/logout');
    try {
      final response = await _post(
        uri,
        headers: _buildHeaders(uri: uri),
      );
      _updateCookiesFromResponse(uri, response);
    } catch (_) {
      // Ignore network errors during logout cleanup
    }
  }

  /// Appendix D.1 & Transaction [613]: Report device info with X-Sign to prevent 999001 risk control.
  Future<void> reportDeviceTrust(String userId) async {
    final uri = Uri.parse('$apiBaseUrl/jtouch/api/report/v2');
    final (deviceId, deviceInfo) = await _getDeviceIdentity();
    final body = jsonEncode({
      'push_type': 0,
      'app_type': 0,
      'app_version': ZhuzherCrypto.appVersionName,
      'user_id': userId,
      'push_id': deviceId.substring(0, min(19, deviceId.length)),
      'device_token': deviceId,
      'os_type': 1,
      'os_version': deviceInfo.osVersion,
      'system_enable': 0,
      'model': deviceInfo.model,
    });
    final response = await _post(
      uri,
      headers: _buildHeaders(uri: uri, deviceEncryptSign: true),
      body: body,
    );
    _updateCookiesFromResponse(uri, response);
  }

  /// Transaction [610]: Fetch main street code for `Zhuzher-Street-Code`.
  Future<String?> fetchMainStreetCode() async {
    final uri = Uri.parse('$apiBaseUrl/hermes/api/street/main');
    final response = await _get(
      uri,
      headers: _buildHeaders(uri: uri, includeContentType: false),
    );
    _updateCookiesFromResponse(uri, response);
    final result = _unwrapBaseResponse(response);
    if (result is Map<String, dynamic>) {
      return result['streetCode']?.toString();
    }
    return null;
  }

  /// §5.1 step 1: `GET /p/chaos/snare/api/zhuzher/user/detail`.
  Future<UserDetailDto> fetchUserDetail() async {
    final uri = Uri.parse('$chaosBaseUrl/snare/api/zhuzher/user/detail');
    final response = await _get(
      uri,
      headers: _buildHeaders(uri: uri, includeContentType: false),
    );
    _updateCookiesFromResponse(uri, response);
    final result = _unwrapBaseResponse(response);
    if (result is Map<String, dynamic>) {
      return UserDetailDto.fromJson(result);
    }
    throw const ApiException(code: -1, message: '无法解析用户详情');
  }

  /// §5.1 step 2: `GET /p/chaos/snare/api/zhuzher/project/houses/{projectCode}`.
  Future<List<HouseDto>> fetchProjectHouses(String projectCode) async {
    final uri = Uri.parse('$chaosBaseUrl/snare/api/zhuzher/project/houses/$projectCode');
    final response = await _get(
      uri,
      headers: _buildHeaders(
        uri: uri,
        includeContentType: false,
        overrideProjectCode: projectCode,
      ),
    );
    _updateCookiesFromResponse(uri, response);
    final result = _unwrapBaseResponse(response);
    if (result is List) {
      return result
          .whereType<Map<String, dynamic>>()
          .map(HouseDto.fromJson)
          .toList();
    }
    return const [];
  }

  /// §5.1 step 3: `POST /p/chaos/spass/api/open/v2/devices`.
  Future<List<EasygoDeviceDto>> fetchEasygoDevices({
    required String buildingCode,
    required String houseCode,
    required String projectCode,
  }) async {
    final uri = Uri.parse('$chaosBaseUrl/spass/api/open/v2/devices');
    final body = jsonEncode([
      {
        'buildingCode': buildingCode,
        'houseCode': houseCode,
        'projectCode': projectCode,
      },
    ]);
    final response = await _post(
      uri,
      headers: _buildHeaders(uri: uri, overrideProjectCode: projectCode),
      body: body,
    );
    _updateCookiesFromResponse(uri, response);
    final result = _unwrapBaseResponse(response);
    if (result is List) {
      return result
          .whereType<Map<String, dynamic>>()
          .map(EasygoDeviceDto.fromJson)
          .toList();
    }
    return const [];
  }

  /// §5.1 step 4: `GET /p/chaos/fd/api/entrance/v1/devices?type=yunding`.
  Future<List<YdDeviceDto>> fetchYundingDevices({String? projectCode}) async {
    final uri = Uri.parse('$chaosBaseUrl/fd/api/entrance/v1/devices?type=yunding');
    final response = await _get(
      uri,
      headers: _buildHeaders(
        uri: uri,
        includeContentType: false,
        overrideProjectCode: projectCode,
      ),
    );
    _updateCookiesFromResponse(uri, response);
    final result = _unwrapBaseResponse(response);
    if (result is Map<String, dynamic>) {
      final ydList = result['yunding'];
      if (ydList is List) {
        return ydList
            .whereType<Map<String, dynamic>>()
            .map(YdDeviceDto.fromJson)
            .toList();
      }
    }
    return const [];
  }

  /// §5.1 step 6 & §5.8: `GET /p/chaos/flowersea/app/config?type=podConfig`.
  Future<PodConfigDto> fetchPodConfig({String? projectCode}) async {
    final uri = Uri.parse('$chaosBaseUrl/flowersea/app/config?type=podConfig');
    final response = await _get(
      uri,
      headers: _buildHeaders(
        uri: uri,
        includeContentType: false,
        overrideProjectCode: projectCode,
      ),
    );
    _updateCookiesFromResponse(uri, response);
    final result = _unwrapBaseResponse(response);
    if (result is Map<String, dynamic>) {
      return PodConfigDto.fromJson(result);
    }
    return const PodConfigDto();
  }

  /// §5.8 Old YMT QR code: `GET /p/chaos/chaos/api/ymt/v1/user`.
  Future<YmtQrDto> fetchYmtQrCode({String? projectCode}) async {
    final uri = Uri.parse('$chaosBaseUrl/chaos/api/ymt/v1/user');
    final response = await _get(
      uri,
      headers: _buildHeaders(
        uri: uri,
        includeContentType: false,
        overrideProjectCode: projectCode,
      ),
    );
    _updateCookiesFromResponse(uri, response);
    final result = _unwrapBaseResponse(response);
    if (result is Map<String, dynamic>) {
      return YmtQrDto.fromJson(result);
    }
    throw const ApiException(code: -1, message: '获取一码通二维码失败');
  }

  /// §5.3 & §5.8 New QR code / BLE `generate/info`: `POST /p/chaos/spass/api/open/v2/generate/info`.
  Future<OpenInfoDto> fetchGenerateInfo({
    required String projectCode,
    required String houseCode,
  }) async {
    final uri = Uri.parse('$chaosBaseUrl/spass/api/open/v2/generate/info');
    final body = jsonEncode({
      'projectCode': projectCode,
      'houseCode': houseCode,
    });
    final response = await _post(
      uri,
      headers: _buildHeaders(uri: uri, overrideProjectCode: projectCode),
      body: body,
    );
    _updateCookiesFromResponse(uri, response);
    final result = _unwrapBaseResponse(response);
    if (result is Map<String, dynamic>) {
      return OpenInfoDto.fromJson(result);
    }
    throw const ApiException(code: -1, message: '获取加密通行信息失败');
  }

  /// §5.6 & §5.7 Transaction [694]: `POST {ACS}/appi/busi/reserve/getAuthList`.
  Future<List<WrDeviceDto>> fetchAcsAuthList({
    required String propertyCode,
    required String projectCode,
    required String userName,
  }) async {
    // Field order matches transaction [694]
    final bodyStr = jsonEncode({
      'propertyCode': propertyCode,
      'projectCode': projectCode,
      'userName': userName,
    });
    final timestampSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final sign = ZhuzherCrypto.computeAcsSign(
      jsonBody: bodyStr,
      timestampSec: timestampSec,
    );
    final uri = Uri.parse(
      '$acsBaseUrl/appi/busi/reserve/getAuthList?sign=$sign&timestamp=$timestampSec',
    );
    final response = await _post(
      uri,
      headers: _buildHeaders(uri: uri, overrideProjectCode: projectCode),
      body: bodyStr,
    );
    _updateCookiesFromResponse(uri, response);
    final result = _unwrapBaseResponse(response);
    if (result is List) {
      return result
          .whereType<Map<String, dynamic>>()
          .map(WrDeviceDto.fromJson)
          .where((d) => d.devId.isNotEmpty)
          .toList();
    }
    return const [];
  }

  /// §5.2 Easygo remote door open stage reporting (`open_easygo`).
  Future<void> reportEasygoStage({
    required int way,
    required int status,
  }) async {
    final uri = Uri.parse('$chaosBaseUrl/fd/api/entrance/v1/open_easygo');
    final body = jsonEncode({
      'way': way,
      'status': status,
    });
    try {
      final response = await _post(
        uri,
        headers: _buildHeaders(uri: uri),
        body: body,
      );
      _updateCookiesFromResponse(uri, response);
    } catch (_) {
      // §5.2 Stage report is telemetry and non-blocking for physical door opening
    }
  }

  /// §5.2 Easygo remote door opening (`POST /p/chaos/fd/api/entrance/v1/easygo/open`).
  Future<void> openEasygoRemote(String deviceCode) async {
    await reportEasygoStage(way: 2, status: 2);
    final uri = Uri.parse('$chaosBaseUrl/fd/api/entrance/v1/easygo/open');
    final body = jsonEncode({'device_code': deviceCode});
    final response = await _post(
      uri,
      headers: _buildHeaders(uri: uri),
      body: body,
    );
    _updateCookiesFromResponse(uri, response);
    _unwrapBaseResponse(response);
    await reportEasygoStage(way: 1, status: 1);
  }

  /// §5.4 Wanrui (`WR`) remote door opening (`POST {ACS}/appi/busi/remote/openRemote`).
  Future<void> openWanruiRemote({
    required String userName,
    required String devId,
    required String buildingCode,
    required String propertyCode,
    required String projectCode,
  }) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final timestampSec = nowMs ~/ 1000;
    final rng = Random.secure();
    final openUnique =
        List<int>.generate(16, (_) => rng.nextInt(256))
            .map((b) => b.toRadixString(16).padLeft(2, '0'))
            .join();

    final bodyStr = jsonEncode({
      'userName': userName,
      'devId': devId,
      'openUnique': openUnique,
      'openDate': nowMs.toString(),
      'devName': devId,
      'openWay': '3',
      'buildingCode': buildingCode,
      'propertyCode': propertyCode,
      'projectCode': projectCode,
    });

    // §5.4 Explicit single timestampSec to avoid cross-second mismatch
    final sign = ZhuzherCrypto.computeAcsSign(
      jsonBody: bodyStr,
      timestampSec: timestampSec,
    );

    final uri = Uri.parse(
      '$acsBaseUrl/appi/busi/remote/openRemote'
      '?sign=$sign'
      '&timestamp=$timestampSec'
      '&accessToken=${ZhuzherCrypto.acsAccessToken}'
      '&mchId=${ZhuzherCrypto.acsMchId}',
    );

    final response = await _post(
      uri,
      headers: _buildHeaders(uri: uri, overrideProjectCode: projectCode),
      body: bodyStr,
    );
    _updateCookiesFromResponse(uri, response);
    _unwrapBaseResponse(response);
  }

  /// §5.5 Yunding (`YD`) remote door opening (`GET /p/chaos/fd/api/entrance/v1/open_access_control`).
  Future<void> openYundingRemote(String uuid) async {
    final uri = Uri.parse(
      '$chaosBaseUrl/fd/api/entrance/v1/open_access_control?uuid=${Uri.encodeQueryComponent(uuid)}',
    );
    final response = await _get(
      uri,
      headers: _buildHeaders(uri: uri, includeContentType: false),
    );
    _updateCookiesFromResponse(uri, response);
    _unwrapBaseResponse(response);
  }
}
