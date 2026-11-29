import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../domain/models/cloud_sync.dart';

class CloudFetchResult {
  final bool isNotModified;
  final CloudSessionSnapshot? snapshot;

  const CloudFetchResult.notModified() : isNotModified = true, snapshot = null;

  const CloudFetchResult.empty() : isNotModified = false, snapshot = null;

  const CloudFetchResult.session(CloudSessionSnapshot this.snapshot)
    : isNotModified = false;

  bool get hasSession => snapshot != null;
}

class CloudPreferencesFetchResult {
  final bool isNotModified;
  final CloudPreferencesSnapshot? snapshot;

  const CloudPreferencesFetchResult.notModified()
    : isNotModified = true,
      snapshot = null;

  const CloudPreferencesFetchResult.empty()
    : isNotModified = false,
      snapshot = null;

  const CloudPreferencesFetchResult.preferences(
    CloudPreferencesSnapshot this.snapshot,
  ) : isNotModified = false;

  bool get hasPreferences => snapshot != null;
}

class CloudSyncClient {
  final http.Client _httpClient;
  final bool _allowInsecureLoopback;

  CloudSyncClient({http.Client? httpClient, bool allowInsecureLoopback = false})
    : _httpClient = httpClient ?? http.Client(),
      _allowInsecureLoopback = allowInsecureLoopback;

  Future<CloudFetchResult> fetchSession({
    required String workerUrl,
    required String secret,
    int? ifNoneMatchVersion,
  }) async {
    final response = await _request(
      'GET',
      '/v1/session',
      workerUrl: workerUrl,
      secret: secret,
      ifNoneMatchVersion: ifNoneMatchVersion,
    );
    if (response.statusCode == 304) return const CloudFetchResult.notModified();

    final json = _successJson(response);
    if (json['hasSession'] == false) return const CloudFetchResult.empty();
    return CloudFetchResult.session(_readSession(json));
  }

  Future<CloudSessionSnapshot> putSession({
    required String workerUrl,
    required String secret,
    required CloudSessionSnapshot snapshot,
    int? expectedVersion,
  }) async {
    final response = await _request(
      'PUT',
      '/v1/session',
      workerUrl: workerUrl,
      secret: secret,
      body: {
        'deviceProfile': snapshot.deviceProfile.toJson(),
        'token': snapshot.token.toJson(),
        'v1Token': snapshot.v1Token?.toJson(),
        'cookies': snapshot.cookies,
        'mobile': snapshot.mobile,
        'nickname': snapshot.nickname,
        'expectedVersion': ?expectedVersion,
      },
    );
    return _readSession(_successJson(response));
  }

  Future<CloudPreferencesFetchResult> fetchPreferences({
    required String workerUrl,
    required String secret,
    int? ifNoneMatchVersion,
  }) async {
    final response = await _request(
      'GET',
      '/v1/preferences',
      workerUrl: workerUrl,
      secret: secret,
      ifNoneMatchVersion: ifNoneMatchVersion,
    );
    if (response.statusCode == 304) {
      return const CloudPreferencesFetchResult.notModified();
    }

    final json = _successJson(response);
    if (json['hasPreferences'] == false) {
      return const CloudPreferencesFetchResult.empty();
    }
    try {
      if (json['hasPreferences'] == true &&
          json['preferences'] is Map<String, dynamic>) {
        return CloudPreferencesFetchResult.preferences(
          CloudPreferencesSnapshot.fromJson(
            json['preferences'] as Map<String, dynamic>,
          ),
        );
      }
    } catch (_) {
      throw _invalidResponse;
    }
    throw _invalidResponse;
  }

  Future<CloudPreferencesSnapshot> putPreferences({
    required String workerUrl,
    required String secret,
    required CloudPreferencesSnapshot snapshot,
    int? expectedVersion,
  }) async {
    final response = await _request(
      'PUT',
      '/v1/preferences',
      workerUrl: workerUrl,
      secret: secret,
      body: {
        'favoriteDevicesByProject': snapshot.favoriteDevicesByProject,
        'quickDeviceOrderByProject': snapshot.quickDeviceOrderByProject,
        'doorLocations': {
          for (final entry in snapshot.doorLocations.entries)
            entry.key: entry.value.toJson(),
        },
        'disabledDoorLocationKeys': snapshot.disabledDoorLocationKeys,
        'expectedVersion': ?expectedVersion,
      },
    );
    return _readPreferences(_successJson(response));
  }

  Future<void> deletePreferences({
    required String workerUrl,
    required String secret,
  }) async {
    final response = await _request(
      'DELETE',
      '/v1/preferences',
      workerUrl: workerUrl,
      secret: secret,
    );
    if (response.statusCode != 204 && response.statusCode != 200) {
      throw _responseError(response);
    }
  }

  Future<({CloudSessionSnapshot session, bool refreshed})> refreshSession({
    required String workerUrl,
    required String secret,
  }) async {
    final response = await _request(
      'POST',
      '/v1/session/refresh',
      workerUrl: workerUrl,
      secret: secret,
    );
    final json = _successJson(response);
    final refreshed = json['refreshed'];
    if (refreshed is! bool) throw _invalidResponse;
    return (session: _readSession(json), refreshed: refreshed);
  }

  Future<void> deleteSession({
    required String workerUrl,
    required String secret,
  }) async {
    final response = await _request(
      'DELETE',
      '/v1/session',
      workerUrl: workerUrl,
      secret: secret,
    );
    if (response.statusCode != 204 && response.statusCode != 200) {
      throw _responseError(response);
    }
  }

  Future<http.Response> _request(
    String method,
    String path, {
    required String workerUrl,
    required String secret,
    int? ifNoneMatchVersion,
    Map<String, dynamic>? body,
  }) async {
    final baseUrl = _validatedBaseUrl(workerUrl);
    final secretError = CloudSyncConfig.validateSecret(secret);
    if (secretError != null) {
      throw CloudSyncException(code: 400, message: secretError);
    }
    final request = http.Request(method, Uri.parse('$baseUrl$path'))
      ..followRedirects = false
      ..headers.addAll({
        'Authorization': 'Bearer ${secret.trim()}',
        'Accept': 'application/json',
        if (ifNoneMatchVersion != null)
          'If-None-Match': '"$ifNoneMatchVersion"',
      });
    if (body != null) {
      request.headers['Content-Type'] = 'application/json; charset=UTF-8';
      request.body = jsonEncode(body);
    }
    try {
      return await _httpClient
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 12));
    } on TimeoutException {
      throw const CloudSyncException(code: -1, message: '连接 Worker 超时');
    } catch (_) {
      throw const CloudSyncException(code: -1, message: '无法连接 Worker');
    }
  }

  String _validatedBaseUrl(String workerUrl) {
    final error = CloudSyncConfig.validateWorkerUrl(workerUrl);
    if (error == null) return CloudSyncConfig.normalizeWorkerUrl(workerUrl);

    final trimmed = workerUrl.trim();
    final uri = Uri.tryParse(trimmed);
    if (_allowInsecureLoopback &&
        uri?.scheme == 'http' &&
        (uri?.host == 'localhost' || uri?.host == '127.0.0.1') &&
        CloudSyncConfig.validateWorkerUrl('https:${trimmed.substring(5)}') ==
            null) {
      return uri.toString().replaceFirst(RegExp(r'/+$'), '');
    }
    throw CloudSyncException(code: 400, message: error);
  }

  static const _invalidResponse = CloudSyncException(
    code: -1,
    message: 'Worker 响应格式异常',
  );

  Map<String, dynamic> _successJson(http.Response response) {
    if (response.statusCode != 200) throw _responseError(response);
    return _decodeJson(response) ?? (throw _invalidResponse);
  }

  Map<String, dynamic>? _decodeJson(http.Response response) {
    try {
      final json = jsonDecode(utf8.decode(response.bodyBytes));
      if (json is Map<String, dynamic>) return json;
    } on FormatException {
      // Keep raw responses out of errors.
    }
    return null;
  }

  CloudSessionSnapshot _readSession(Map<String, dynamic> json) {
    try {
      if (json['hasSession'] == true) {
        return CloudSessionSnapshot.fromJson(
          json['session'] as Map<String, dynamic>,
        );
      }
    } catch (_) {
      throw _invalidResponse;
    }
    throw _invalidResponse;
  }

  CloudPreferencesSnapshot _readPreferences(Map<String, dynamic> json) {
    try {
      if (json['hasPreferences'] == true &&
          json['preferences'] is Map<String, dynamic>) {
        return CloudPreferencesSnapshot.fromJson(
          json['preferences'] as Map<String, dynamic>,
        );
      }
    } catch (_) {
      throw _invalidResponse;
    }
    throw _invalidResponse;
  }

  CloudSyncException _responseError(http.Response response) {
    final status = response.statusCode;
    switch (status) {
      case 401:
      case 403:
      case 404:
        return const CloudSyncException(
          code: 404,
          message: '无法连接 Worker 或访问密钥无效',
          isAuthOrNotFound: true,
        );
      case 409:
        return const CloudSyncException(
          code: 409,
          message: '云端会话已变更，请重新同步',
          isVersionConflict: true,
        );
      case 502:
        final json = _decodeJson(response);
        final code = json != null && json['error'] == 'upstream_refresh_failed'
            ? json['code']
            : null;
        return CloudSyncException(
          code: code is int ? code : status,
          message: 'Worker 刷新住这儿会话失败',
        );
      default:
        return CloudSyncException(
          code: status,
          message: 'Worker 请求失败 ($status)',
        );
    }
  }
}
