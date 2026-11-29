import 'dart:convert';

import '../../data/models/api_models.dart';
import 'auto_unlock_settings.dart';
import 'user_session.dart';

enum AuthMode { local, cloudSync }

enum CloudRefreshStatus { never, ok, failed }

enum CloudLogoutScope { localOnly, clearCloudAndLogout }

enum CloudConnectOutcome { connectedWithSession, connectedEmpty }

enum CloudManualSyncStatus { synced, upToDate, sessionCleared, failed }

class CloudManualSyncResult {
  final CloudManualSyncStatus status;
  final String message;
  final UserSession? session;

  const CloudManualSyncResult({
    required this.status,
    required this.message,
    this.session,
  });
}

class SharedDeviceProfile {
  final String deviceUuid;
  final String model;
  final String osVersion;

  const SharedDeviceProfile({
    required this.deviceUuid,
    required this.model,
    required this.osVersion,
  });

  factory SharedDeviceProfile.fromJson(Map<String, dynamic> json) =>
      SharedDeviceProfile(
        deviceUuid: json['deviceUuid'] as String,
        model: json['model'] as String,
        osVersion: json['osVersion'] as String,
      );

  Map<String, dynamic> toJson() => {
    'deviceUuid': deviceUuid,
    'model': model,
    'osVersion': osVersion,
  };

  bool get isValid => deviceUuid.trim().isNotEmpty && deviceUuid.length <= 64;
}

class CloudSyncConfig {
  static const _unspecified = Object();

  final String workerUrl;
  final String secret;
  final int? syncedVersion;
  final int? preferencesSyncedVersion;
  final DateTime? lastSyncedAt;
  final DateTime? lastRefreshedAt;
  final CloudRefreshStatus lastRefreshStatus;
  final int? lastRefreshErrorCode;

  CloudSyncConfig({
    required String workerUrl,
    required String secret,
    this.syncedVersion,
    this.preferencesSyncedVersion,
    DateTime? lastSyncedAt,
    DateTime? lastRefreshedAt,
    this.lastRefreshStatus = CloudRefreshStatus.never,
    this.lastRefreshErrorCode,
  }) : workerUrl = normalizeWorkerUrl(workerUrl),
       secret = secret.trim(),
       lastSyncedAt = lastSyncedAt?.toUtc(),
       lastRefreshedAt = lastRefreshedAt?.toUtc();

  factory CloudSyncConfig.fromJson(Map<String, dynamic> json) =>
      CloudSyncConfig(
        workerUrl: json['workerUrl'] as String,
        secret: json['secret'] as String,
        syncedVersion: json['syncedVersion'] as int?,
        preferencesSyncedVersion: json['preferencesSyncedVersion'] as int?,
        lastSyncedAt: _readTime(json['lastSyncedAt']),
        lastRefreshedAt: _readTime(json['lastRefreshedAt']),
        lastRefreshStatus: CloudRefreshStatus.values.byName(
          (json['lastRefreshStatus'] as String?) ?? 'never',
        ),
        lastRefreshErrorCode: json['lastRefreshErrorCode'] as int?,
      );

  static DateTime? _readTime(Object? value) =>
      value is String ? DateTime.tryParse(value)?.toUtc() : null;

  Map<String, dynamic> toJson() => {
    'workerUrl': workerUrl,
    'secret': secret,
    'syncedVersion': syncedVersion,
    'preferencesSyncedVersion': preferencesSyncedVersion,
    'lastSyncedAt': lastSyncedAt?.toIso8601String(),
    'lastRefreshedAt': lastRefreshedAt?.toIso8601String(),
    'lastRefreshStatus': lastRefreshStatus.name,
    'lastRefreshErrorCode': lastRefreshErrorCode,
  };

  CloudSyncConfig copyWith({
    String? workerUrl,
    String? secret,
    Object? syncedVersion = _unspecified,
    Object? preferencesSyncedVersion = _unspecified,
    Object? lastSyncedAt = _unspecified,
    Object? lastRefreshedAt = _unspecified,
    CloudRefreshStatus? lastRefreshStatus,
    Object? lastRefreshErrorCode = _unspecified,
  }) => CloudSyncConfig(
    workerUrl: workerUrl ?? this.workerUrl,
    secret: secret ?? this.secret,
    syncedVersion: identical(syncedVersion, _unspecified)
        ? this.syncedVersion
        : syncedVersion as int?,
    preferencesSyncedVersion: identical(preferencesSyncedVersion, _unspecified)
        ? this.preferencesSyncedVersion
        : preferencesSyncedVersion as int?,
    lastSyncedAt: identical(lastSyncedAt, _unspecified)
        ? this.lastSyncedAt
        : lastSyncedAt as DateTime?,
    lastRefreshedAt: identical(lastRefreshedAt, _unspecified)
        ? this.lastRefreshedAt
        : lastRefreshedAt as DateTime?,
    lastRefreshStatus: lastRefreshStatus ?? this.lastRefreshStatus,
    lastRefreshErrorCode: identical(lastRefreshErrorCode, _unspecified)
        ? this.lastRefreshErrorCode
        : lastRefreshErrorCode as int?,
  );

  String get workerHost => normalizedBaseUri?.host ?? workerUrl;

  Uri? get normalizedBaseUri =>
      validateWorkerUrl(workerUrl) == null ? Uri.parse(workerUrl) : null;

  static String? validateWorkerUrl(String raw) {
    final trimmed = raw.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        RegExp(r'[\s\\]').hasMatch(trimmed)) {
      return '请输入有效的 HTTPS Worker 地址';
    }
    final hasUserInfo = RegExp(
      r'^https://[^/?#]*@',
      caseSensitive: false,
    ).hasMatch(trimmed);
    if (hasUserInfo || uri.hasQuery || uri.hasFragment) {
      return 'Worker 地址不能包含用户信息、查询参数或片段';
    }
    return null;
  }

  static String? validateSecret(String raw) {
    final trimmed = raw.trim();
    if (trimmed.length < 32) return '访问密钥至少需要 32 个字符';
    if (RegExp(r'[\s,\x00-\x1f\x7f]').hasMatch(trimmed)) {
      return '访问密钥不能包含空白、逗号或控制字符';
    }
    return null;
  }

  static String normalizeWorkerUrl(String raw) {
    final trimmed = raw.trim();
    if (validateWorkerUrl(trimmed) != null) return trimmed;
    return Uri.parse(trimmed).toString().replaceFirst(RegExp(r'/+$'), '');
  }

  String toPairingJson() => jsonEncode({'url': workerUrl, 'secret': secret});

  static ({String workerUrl, String secret})? tryParsePairingInput(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final url = decoded['url'];
      final secret = decoded['secret'];
      if (url is! String ||
          secret is! String ||
          validateWorkerUrl(url) != null ||
          validateSecret(secret) != null) {
        return null;
      }
      return (workerUrl: normalizeWorkerUrl(url), secret: secret.trim());
    } on FormatException {
      return null;
    }
  }
}

class CloudPreferencesSnapshot {
  final int schemaVersion;
  final int version;
  final int updatedAt;
  final Map<String, List<String>> favoriteDevicesByProject;
  final Map<String, List<String>> quickDeviceOrderByProject;
  final Map<String, DoorLocation> doorLocations;
  final List<String> disabledDoorLocationKeys;

  const CloudPreferencesSnapshot({
    this.schemaVersion = 1,
    required this.version,
    required this.updatedAt,
    this.favoriteDevicesByProject = const {},
    this.quickDeviceOrderByProject = const {},
    this.doorLocations = const {},
    this.disabledDoorLocationKeys = const [],
  });

  factory CloudPreferencesSnapshot.fromJson(Map<String, dynamic> json) {
    final schemaVersion = json['schemaVersion'];
    final version = json['version'];
    final updatedAt = json['updatedAt'];
    if (schemaVersion is! int ||
        schemaVersion != 1 ||
        version is! int ||
        version < 1 ||
        updatedAt is! int ||
        updatedAt < 0) {
      throw const FormatException('无效的云端偏好');
    }

    final favorites = _readProjectLists(json['favoriteDevicesByProject']);
    final quickOrder = _readProjectLists(json['quickDeviceOrderByProject']);
    final locations = _readDoorLocations(json['doorLocations']);
    final disabled = _readStringList(json['disabledDoorLocationKeys']);
    if (favorites == null ||
        quickOrder == null ||
        locations == null ||
        disabled == null) {
      throw const FormatException('无效的云端偏好');
    }

    return CloudPreferencesSnapshot(
      schemaVersion: schemaVersion,
      version: version,
      updatedAt: updatedAt,
      favoriteDevicesByProject: favorites,
      quickDeviceOrderByProject: quickOrder,
      doorLocations: locations,
      disabledDoorLocationKeys: disabled,
    );
  }

  Map<String, dynamic> toJson() => {
    'schemaVersion': schemaVersion,
    'version': version,
    'updatedAt': updatedAt,
    'favoriteDevicesByProject': favoriteDevicesByProject,
    'quickDeviceOrderByProject': quickDeviceOrderByProject,
    'doorLocations': {
      for (final entry in doorLocations.entries)
        entry.key: entry.value.toJson(),
    },
    'disabledDoorLocationKeys': disabledDoorLocationKeys,
  };

  bool get isEmpty =>
      favoriteDevicesByProject.values.every((value) => value.isEmpty) &&
      quickDeviceOrderByProject.values.every((value) => value.isEmpty) &&
      doorLocations.isEmpty &&
      disabledDoorLocationKeys.isEmpty;
}

Map<String, List<String>>? _readProjectLists(Object? raw) {
  if (raw is! Map) return null;
  final result = <String, List<String>>{};
  for (final entry in raw.entries) {
    final key = entry.key;
    final values = _readStringList(entry.value);
    if (key is! String ||
        key.trim().isEmpty ||
        key.length > 128 ||
        values == null) {
      return null;
    }
    result[key.trim()] = values;
  }
  return result;
}

List<String>? _readStringList(Object? raw) {
  if (raw is! List) return null;
  final result = <String>[];
  final seen = <String>{};
  for (final value in raw) {
    if (value is! String || value.trim().isEmpty || value.length > 128) {
      return null;
    }
    if (seen.add(value)) result.add(value);
  }
  return result;
}

Map<String, DoorLocation>? _readDoorLocations(Object? raw) {
  if (raw is! Map) return null;
  final result = <String, DoorLocation>{};
  for (final entry in raw.entries) {
    final key = entry.key;
    if (key is! String ||
        key.trim().isEmpty ||
        key.length > 128 ||
        entry.value is! Map) {
      return null;
    }
    final rawLocation = (entry.value as Map).map(
      (key, value) => MapEntry(key.toString(), value),
    );
    final deviceKey = rawLocation['deviceKey'];
    final deviceName = rawLocation['deviceName'];
    final latitude = rawLocation['latitude'];
    final longitude = rawLocation['longitude'];
    final accuracy = rawLocation['accuracyMeters'];
    final savedAt = rawLocation['savedAt'];
    if (deviceKey is! String ||
        deviceKey.trim().isEmpty ||
        deviceKey.length > 128 ||
        deviceName is! String ||
        deviceName.length > 256 ||
        latitude is! num ||
        !latitude.isFinite ||
        latitude < -90 ||
        latitude > 90 ||
        longitude is! num ||
        !longitude.isFinite ||
        longitude < -180 ||
        longitude > 180 ||
        accuracy is! num ||
        !accuracy.isFinite ||
        accuracy < 0 ||
        savedAt is! String ||
        savedAt.trim().isEmpty ||
        savedAt.length > 64) {
      return null;
    }
    result[key] = DoorLocation.fromJson(rawLocation);
  }
  return result;
}

class CloudSessionSnapshot {
  final int schemaVersion;
  final int version;
  final int updatedAt;
  final int lastRefreshedAt;
  final CloudRefreshStatus lastRefreshStatus;
  final int? lastRefreshErrorCode;
  final SharedDeviceProfile deviceProfile;
  final TokenDataDto token;
  final V1TokenDto? v1Token;
  final Map<String, Map<String, String>> cookies;
  final String mobile;
  final String nickname;

  const CloudSessionSnapshot({
    this.schemaVersion = 1,
    required this.version,
    required this.updatedAt,
    required this.lastRefreshedAt,
    required this.lastRefreshStatus,
    this.lastRefreshErrorCode,
    required this.deviceProfile,
    required this.token,
    this.v1Token,
    this.cookies = const {},
    this.mobile = '',
    this.nickname = '',
  });

  factory CloudSessionSnapshot.fromJson(Map<String, dynamic> json) {
    final schemaVersion = json['schemaVersion'] as int;
    final version = json['version'] as int;
    final updatedAt = json['updatedAt'] as int;
    final lastRefreshedAt = json['lastRefreshedAt'] as int;
    final profile = SharedDeviceProfile.fromJson(
      json['deviceProfile'] as Map<String, dynamic>,
    );
    final rawToken = json['token'] as Map<String, dynamic>;
    final rawV1 = json['v1Token'] as Map<String, dynamic>?;
    if (schemaVersion != 1 ||
        version < 1 ||
        updatedAt < 0 ||
        lastRefreshedAt < 0 ||
        !profile.isValid ||
        !_validToken(rawToken, isV1: false) ||
        (rawV1 != null && !_validToken(rawV1, isV1: true))) {
      throw const FormatException('无效的云端会话');
    }
    final cookies = json['cookies'] as Map<String, dynamic>;
    return CloudSessionSnapshot(
      schemaVersion: schemaVersion,
      version: version,
      updatedAt: updatedAt,
      lastRefreshedAt: lastRefreshedAt,
      lastRefreshStatus: CloudRefreshStatus.values.byName(
        json['lastRefreshStatus'] as String,
      ),
      lastRefreshErrorCode: json['lastRefreshErrorCode'] as int?,
      deviceProfile: profile,
      token: TokenDataDto.fromJson(rawToken),
      v1Token: rawV1 == null ? null : V1TokenDto.fromJson(rawV1),
      cookies: {
        for (final host in const ['api.5th.zone', 'acs.vankeservice.com'])
          if (cookies[host] case final Map<String, dynamic> entries)
            host: {
              for (final entry in entries.entries)
                if (entry.value case final String value) entry.key: value,
            },
      },
      mobile: json['mobile'] as String,
      nickname: json['nickname'] as String,
    );
  }

  static bool _validToken(Map<String, dynamic> json, {required bool isV1}) {
    final accessToken = json['accessToken'];
    final expires = json['expires'];
    final userId = json['userID'];
    final expiresIn = json['expiresIn'];
    return accessToken is String &&
        accessToken.trim().isNotEmpty &&
        json['refreshToken'] is String &&
        expires is int &&
        expires >= (isV1 ? 0 : 1) &&
        json['tokenType'] is String &&
        (isV1 ||
            (userId is String &&
                userId.trim().isNotEmpty &&
                expiresIn is int &&
                expiresIn >= 0 &&
                json['scope'] is String));
  }

  Map<String, dynamic> toJson() => {
    'schemaVersion': schemaVersion,
    'version': version,
    'updatedAt': updatedAt,
    'lastRefreshedAt': lastRefreshedAt,
    'lastRefreshStatus': lastRefreshStatus.name,
    'lastRefreshErrorCode': lastRefreshErrorCode,
    'deviceProfile': deviceProfile.toJson(),
    'token': token.toJson(),
    'v1Token': v1Token?.toJson(),
    'cookies': cookies,
    'mobile': mobile,
    'nickname': nickname,
  };
}

class CloudConnectResult {
  final CloudConnectOutcome outcome;
  final UserSession? session;
  final CloudSyncConfig config;

  const CloudConnectResult({
    required this.outcome,
    this.session,
    required this.config,
  });
}

class CloudSyncException implements Exception {
  final int code;
  final String message;
  final bool isAuthOrNotFound;
  final bool isVersionConflict;

  const CloudSyncException({
    required this.code,
    required this.message,
    this.isAuthOrNotFound = false,
    this.isVersionConflict = false,
  });

  @override
  String toString() => message;
}
