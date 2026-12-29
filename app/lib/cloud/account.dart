import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../data/settings.dart';
import 'api.dart';

/// Version of the privacy policy and health-data consent shown at sign-up and on the consent screen (server CONSENT_VERSION).
const consentVersion = '2026-11';

/// The signed-in Glu-One account: session token (kept in the Keychain / Android Keystore), profile and plan.
class Account extends ChangeNotifier {
  Account(this.settings);

  final AppSettings settings;
  static const _storage = FlutterSecureStorage();
  static const _tokenKey = 'gluone.session';
  static const _cacheKey = 'gluone.account';

  String? _token;
  Map<String, dynamic>? user;
  Map<String, dynamic>? plan;
  Map<String, dynamic>? subscription;

  /// Counts consent changes, so that a profile requested before one doesn't undo it.
  int _consentChanges = 0;

  bool get signedIn => _token != null;
  String? get token => _token;
  String get userId => (user?['id'] as String?) ?? '';
  String get email => (user?['email'] as String?) ?? '';
  String get displayName => (user?['name'] as String?)?.isNotEmpty == true ? user!['name'] as String : email;
  Map<String, dynamic> get features => Map<String, dynamic>.from((plan?['features'] as Map?) ?? const {});
  int get maxFollowers => (features['maxFollowers'] as num?)?.toInt() ?? 2;
  bool get isPlus => (plan?['id'] as String?) != null && plan!['id'] != 'free';
  String get planName => (plan?['name'] as String?) ?? 'Free';

  /// When the person withdrew consent to storing health data on the server; null while the consent is valid.
  DateTime? get healthConsentWithdrawnAt => DateTime.tryParse((user?['healthConsentWithdrawnAt'] as String?) ?? '')?.toLocal();
  bool get healthConsentWithdrawn => user?['healthConsentWithdrawnAt'] != null;

  GluApi get api => GluApi(settings.serverUrl, token: _token);

  Future<void> load() async {
    try {
      _token = await _storage.read(key: _tokenKey);
      final cached = await _storage.read(key: _cacheKey);
      if (cached != null) _apply(Map<String, dynamic>.from(jsonDecode(cached) as Map), save: false);
    } catch (_) {
      _token = null;
    }
    notifyListeners();
    if (_token != null) unawaited(refresh());
  }

  /// Re-reads profile and plan; false if the server couldn't be asked. Signs out locally if the server no longer accepts
  /// the session.
  Future<bool> refresh() async {
    final session = _token;
    if (session == null) return false;
    try {
      final before = _consentChanges;
      final me = await api.get('/me');
      if (session != _token) return false; // signed out, or somebody else signed in, in the meantime
      if (before != _consentChanges) return await refresh();
      _apply(me);
      return true;
    } on ApiException catch (e) {
      if (e.status == 401 && session == _token) await _clear();
      return false;
    }
  }

  void _apply(Map<String, dynamic> me, {bool save = true}) {
    user = me['user'] == null ? user : Map<String, dynamic>.from(me['user'] as Map);
    if (me.containsKey('plan')) plan = me['plan'] == null ? null : Map<String, dynamic>.from(me['plan'] as Map);
    if (me.containsKey('subscription')) subscription = me['subscription'] == null ? null : Map<String, dynamic>.from(me['subscription'] as Map);
    if (save) unawaited(_storage.write(key: _cacheKey, value: jsonEncode({'user': user, 'plan': plan, 'subscription': subscription})));
    notifyListeners();
  }

  Future<void> signUp({required String email, required String password, required String name}) async {
    final r = await GluApi(settings.serverUrl).post('/auth/signup', body: {
      'email': email.trim(),
      'password': password,
      'name': name.trim(),
      'language': settings.language,
      'consent': {'version': consentVersion, 'healthData': true},
    });
    await _signedIn(r);
  }

  Future<void> signIn({required String email, required String password}) async {
    final r = await GluApi(settings.serverUrl).post('/auth/login', body: {'email': email.trim(), 'password': password});
    await _signedIn(r);
  }

  Future<void> _signedIn(Map<String, dynamic> r) async {
    _token = r['token'] as String;
    await _storage.write(key: _tokenKey, value: _token);
    _apply({'user': r['user']});
    await refresh();
  }

  Future<void> signOut() async {
    try {
      await api.post('/auth/logout');
    } catch (_) {
      // Signing out locally still works offline.
    }
    await _clear();
  }

  /// Deletes the account and all its data on the server (App Store guideline 5.1.1(v)).
  Future<void> deleteAccount(String password) async {
    await api.delete('/me', body: {'password': password});
    await _clear();
  }

  Future<void> requestPasswordReset(String email) => GluApi(settings.serverUrl).post('/auth/password/forgot', body: {'email': email.trim()});

  Future<void> resetPassword({required String email, required String code, required String password}) =>
      GluApi(settings.serverUrl).post('/auth/password/reset', body: {'email': email.trim(), 'code': code.trim(), 'password': password});

  Future<void> updateProfile(Map<String, dynamic> fields) async {
    final r = await api.patch('/me', body: fields);
    _apply({'user': r['user']});
  }

  /// GDPR Art. 7(3). The server refuses health data from now on; CloudSync stops sending it.
  Future<void> withdrawHealthConsent() async => _changeConsent((api) => api.post('/me/consent/withdraw'));

  Future<void> giveHealthConsent() async =>
      _changeConsent((api) => api.post('/me/consent', body: {'version': consentVersion, 'healthData': true}));

  /// Deletes the health data on the server, after consent was withdrawn. The account stays.
  Future<void> deleteHealthData(String password) async => _changeConsent((api) => api.delete('/me/health-data', body: {'password': password}));

  Future<void> _changeConsent(Future<Map<String, dynamic>> Function(GluApi api) send) async {
    final session = _token;
    final r = await send(api);
    if (session != _token) return;
    _consentChanges++;
    _apply({'user': r['user']});
  }

  Future<void> _clear() async {
    _token = null;
    user = null;
    plan = null;
    subscription = null;
    try {
      await _storage.delete(key: _tokenKey);
      await _storage.delete(key: _cacheKey);
    } catch (_) {}
    notifyListeners();
  }
}
