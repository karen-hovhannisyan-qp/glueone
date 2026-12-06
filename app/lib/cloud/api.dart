import 'dart:convert';

import 'package:http/http.dart' as http;

/// Error from the Glu-One server. [code] is the server's error code (e.g. `invalid_credentials`),
/// or `network` when the server couldn't be reached.
class ApiException implements Exception {
  ApiException(this.status, this.code, [this.detail]);
  final int status;
  final String code;
  final String? detail;

  bool get isNetwork => status == 0;

  @override
  String toString() => 'ApiException($status, $code${detail == null ? '' : ', $detail'})';
}

/// Thin JSON client for the Glu-One server (server/api).
class GluApi {
  GluApi(this.baseUrl, {this.token});

  final String baseUrl;
  final String? token;
  static const _timeout = Duration(seconds: 20);

  Uri _uri(String path, Map<String, String>? query) {
    final base = baseUrl.replaceAll(RegExp(r'/+$'), '');
    final u = Uri.parse('$base/v1$path');
    return query == null ? u : u.replace(queryParameters: query);
  }

  Future<Map<String, dynamic>> get(String path, {Map<String, String>? query}) => _send('GET', path, query: query);
  Future<Map<String, dynamic>> post(String path, {Object? body}) => _send('POST', path, body: body ?? const {});
  Future<Map<String, dynamic>> put(String path, {Object? body}) => _send('PUT', path, body: body ?? const {});
  Future<Map<String, dynamic>> patch(String path, {Object? body}) => _send('PATCH', path, body: body ?? const {});
  Future<Map<String, dynamic>> delete(String path, {Object? body}) => _send('DELETE', path, body: body);

  Future<Map<String, dynamic>> _send(String method, String path, {Object? body, Map<String, String>? query}) async {
    if (baseUrl.isEmpty) throw ApiException(0, 'server_not_set');
    final req = http.Request(method, _uri(path, query));
    req.headers['Accept'] = 'application/json';
    if (token != null) req.headers['Authorization'] = 'Bearer $token';
    if (body != null) {
      req.headers['Content-Type'] = 'application/json';
      req.body = jsonEncode(body);
    }
    http.Response res;
    try {
      res = await http.Response.fromStream(await req.send().timeout(_timeout));
    } catch (_) {
      throw ApiException(0, 'network');
    }
    var json = <String, dynamic>{};
    if (res.body.isNotEmpty) {
      try {
        json = Map<String, dynamic>.from(jsonDecode(res.body) as Map);
      } catch (_) {
        // not JSON (proxy error page)
      }
    }
    if (res.statusCode >= 400) {
      throw ApiException(res.statusCode, (json['error'] as String?) ?? 'http_${res.statusCode}', json['detail'] as String?);
    }
    return json;
  }
}
