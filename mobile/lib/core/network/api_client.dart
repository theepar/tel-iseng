import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config.dart';
import '../identity/device_identity.dart';

class ApiException implements Exception {
  ApiException(this.statusCode, this.code, [this.message = '', this.body]);

  final int statusCode;
  final String code;
  final String message;
  final Object? body;

  bool get isNetwork => statusCode == 0;

  @override
  String toString() =>
      'ApiException($statusCode, $code${message.isEmpty ? '' : ', $message'})';
}

class ApiResponse {
  const ApiResponse(this.statusCode, this.body, this.headers);

  final int statusCode;
  final Object? body;
  final Map<String, String> headers;

  Object? get json => body;
  bool get hasBody => body != null;
}

class ApiClient {
  ApiClient({
    required DeviceIdentity identity,
    http.Client? client,
    String? baseUrl,
  }) : _identity = identity,
       _http = client ?? http.Client(),
       _base = Uri.parse(baseUrl ?? AppConfig.apiBaseUrl);

  DeviceIdentity _identity;
  DeviceIdentity get identity => _identity;
  Future<void>? _retiring;
  final http.Client _http;
  final Uri _base;
  bool _registered = false;
  Future<void>? _registering;

  Uri _uri(String path, [Map<String, String>? query]) {
    final clean = query == null
        ? null
        : (Map.of(query)..removeWhere((_, v) => v.isEmpty));
    return _base.replace(
      path: path,
      queryParameters: (clean == null || clean.isEmpty) ? null : clean,
    );
  }

  Future<ApiResponse> get(
    String path, {
    Map<String, String>? query,
    bool signed = false,
  }) => _send('GET', path, query: query, signed: signed);

  Future<ApiResponse> post(String path, {Object? body, bool signed = true}) =>
      _send('POST', path, body: body, signed: signed);

  Future<ApiResponse> put(String path, {Object? body, bool signed = true}) =>
      _send('PUT', path, body: body, signed: signed);

  Future<ApiResponse> patch(String path, {Object? body, bool signed = true}) =>
      _send('PATCH', path, body: body, signed: signed);

  Future<Object?> retire(Future<DeviceIdentity> Function() replacement) async {
    final gate = Completer<void>();
    _retiring = gate.future;
    try {
      await _registering?.catchError((_) {});
      Object? summary;
      try {
        final res = await _send(
          'DELETE',
          '/api/devices/me',
          signed: true,
          skipRegister: true,
        );
        summary = res.json;
      } on ApiException catch (e) {
        if (e.code != 'device_not_registered') rethrow;
      }
      _identity = await replacement();
      _registered = false;
      return summary;
    } finally {
      _retiring = null;
      gate.complete();
    }
  }

  Future<void> ensureRegistered() {
    if (_registered) return Future.value();
    return _registering ??= _register().whenComplete(() => _registering = null);
  }

  Future<void> _register() async {
    await _send(
      'POST',
      '/api/devices/register',
      body: {'public_key': identity.publicKeyBase64},
      signed: true,
      skipRegister: true,
    );
    _registered = true;
  }

  Future<ApiResponse> _send(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    bool signed = false,
    bool skipRegister = false,
    bool retried = false,
  }) async {
    if (signed && !skipRegister) {
      await _retiring;
      await ensureRegistered();
    }

    final signer = _identity;
    final uri = _uri(path, query);
    final bytes = body == null ? <int>[] : utf8.encode(jsonEncode(body));
    final headers = <String, String>{'Accept': 'application/json'};
    if (body != null) headers['Content-Type'] = 'application/json';
    if (signed) {
      final requestUri = uri.hasQuery ? '${uri.path}?${uri.query}' : uri.path;
      headers.addAll(
        signer.signHeaders(method: method, requestUri: requestUri, body: bytes),
      );
    }

    final request = http.Request(method, uri)
      ..headers.addAll(headers)
      ..bodyBytes = bytes;

    http.Response res;
    try {
      res = await http.Response.fromStream(
        await _http.send(request).timeout(AppConfig.requestTimeout),
      );
    } on TimeoutException {
      throw ApiException(0, 'timeout');
    } on Exception catch (e) {
      throw ApiException(0, 'network', e.toString());
    }

    if (res.statusCode == 204 || res.statusCode == 304) {
      return ApiResponse(res.statusCode, null, res.headers);
    }

    Object? decoded;
    if (res.bodyBytes.isNotEmpty) {
      try {
        decoded = jsonDecode(utf8.decode(res.bodyBytes));
      } on FormatException {
        decoded = null;
      }
    }

    if (res.statusCode >= 200 && res.statusCode < 300) {
      return ApiResponse(res.statusCode, decoded, res.headers);
    }

    final err = decoded is Map ? decoded : const {};
    final code = (err['error'] as String?) ?? 'http_${res.statusCode}';
    final message = (err['message'] as String?) ?? '';

    if (signed &&
        !skipRegister &&
        !retried &&
        _retiring == null &&
        identical(signer, _identity) &&
        code == 'device_not_registered') {
      _registered = false;
      await ensureRegistered();
      return _send(
        method,
        path,
        query: query,
        body: body,
        signed: signed,
        retried: true,
      );
    }
    throw ApiException(res.statusCode, code, message, decoded);
  }

  void close() => _http.close();
}
