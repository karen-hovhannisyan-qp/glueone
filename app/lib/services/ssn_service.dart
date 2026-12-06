import 'dart:convert';

import 'package:http/http.dart' as http;

/// SSN verification through the Glu-One server (server/api). The Yuwell Singapore endpoint only accepts
/// whitelisted server IPs, so the app never calls it directly (Yuwell SSN interface doc §1).
/// Requests carry the signed-in user's session token.
class SsnService {
  SsnService(String baseUrl, {this.token}) : _base = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;

  final String _base;
  final String? token;
  static const _timeout = Duration(seconds: 25);

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        if (token != null && token!.isNotEmpty) 'Authorization': 'Bearer $token',
      };

  /// Interface 1: does Yuwell have a replacement SSN for this sensor?
  Future<SsnCheck> check({required String ssn, String? sn, String? contact}) async {
    final r = await http
        .post(Uri.parse('$_base/v1/ssn/check'),
            headers: _headers, body: jsonEncode({'ssn': ssn, 'sn': sn, 'contact': contact}))
        .timeout(_timeout);
    if (r.statusCode != 200) throw SsnException('check failed (${r.statusCode})');
    final j = jsonDecode(r.body) as Map<String, dynamic>;
    if (j['isSuccess'] != true) throw SsnException((j['detail'] as String?) ?? 'check rejected');
    return SsnCheck(haveNewCode: j['haveNewCode'] == true, newSsn: j['newKrCode'] as String?);
  }

  /// Interface 2: report what the app did (always called, also when there was no new SSN).
  Future<void> report({required String oldSsn, String? newSsn, required bool updated, String? detail, String? serial}) async {
    final r = await http
        .post(Uri.parse('$_base/v1/ssn/report'),
            headers: _headers,
            body: jsonEncode({'oldKrCode': oldSsn, 'newKrCode': newSsn, 'updateResult': updated, 'detail': detail, 'serial': serial}))
        .timeout(_timeout);
    if (r.statusCode != 200) throw SsnException('report failed (${r.statusCode})');
  }

  /// SDK guide §3.4.1.1: the phone's clock must be right before binding. Returns phone − server.
  Future<Duration> clockSkew() async {
    final sent = DateTime.now();
    final r = await http.get(Uri.parse('$_base/v1/time')).timeout(const Duration(seconds: 8));
    final received = DateTime.now();
    final server = DateTime.fromMillisecondsSinceEpoch((jsonDecode(r.body) as Map<String, dynamic>)['nowMs'] as int);
    final mid = sent.add(received.difference(sent) ~/ 2);
    return mid.difference(server);
  }
}

class SsnCheck {
  const SsnCheck({required this.haveNewCode, this.newSsn});
  final bool haveNewCode;
  final String? newSsn;
}

class SsnException implements Exception {
  SsnException(this.message);
  final String message;
  @override
  String toString() => message;
}
