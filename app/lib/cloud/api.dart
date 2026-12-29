import 'dart:convert';
import 'dart:io';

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
    final json = _decode(res.body);
    if (res.statusCode >= 400) throw _error(res.statusCode, json);
    return json;
  }

  /// Saves a response of any size to [file] as it arrives. If anything goes wrong, no partial file is left.
  Future<void> download(String path, File file, {Map<String, String>? query}) async {
    if (baseUrl.isEmpty) throw ApiException(0, 'server_not_set');
    final client = http.Client();
    try {
      final req = http.Request('GET', _uri(path, query));
      if (token != null) req.headers['Authorization'] = 'Bearer $token';
      final res = await client.send(req).timeout(_timeout);
      if (res.statusCode >= 400) throw _error(res.statusCode, _decode(await res.stream.bytesToString().timeout(_timeout)));
      final out = await file.open(mode: FileMode.write);
      try {
        // The time limit is for silence, not for the whole download.
        await for (final chunk in res.stream.timeout(_timeout)) {
          await out.writeFrom(chunk);
        }
      } finally {
        await out.close();
      }
    } catch (e) {
      if (await file.exists()) await file.delete();
      if (e is ApiException || e is FileSystemException) rethrow;
      throw ApiException(0, 'network');
    } finally {
      client.close();
    }
  }

  static Map<String, dynamic> _decode(String body) {
    if (body.isEmpty) return {};
    try {
      return Map<String, dynamic>.from(jsonDecode(body) as Map);
    } catch (_) {
      return {}; // not JSON (proxy error page)
    }
  }

  static ApiException _error(int status, Map<String, dynamic> json) =>
      ApiException(status, (json['error'] as String?) ?? 'http_$status', json['detail'] as String?);
}
