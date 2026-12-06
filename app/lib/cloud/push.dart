import 'dart:async';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';

import 'account.dart';

/// Registers this phone for push notifications (family alerts) with Firebase Cloud Messaging and tells the
/// Glu-One server its token.
///
/// Firebase settings come from the build (`--dart-define=FIREBASE_PROJECT_ID=...`, see docs/STORE_RELEASE.md), so
/// no generated config files are needed. Without them it falls back to native config files if present
/// (google-services.json / GoogleService-Info.plist); with neither, push is off and everything else keeps working.
class PushRegistration {
  static const _projectId = String.fromEnvironment('FIREBASE_PROJECT_ID');
  static const _senderId = String.fromEnvironment('FIREBASE_SENDER_ID');
  static const _androidAppId = String.fromEnvironment('FIREBASE_ANDROID_APP_ID');
  static const _androidApiKey = String.fromEnvironment('FIREBASE_ANDROID_API_KEY');
  static const _iosAppId = String.fromEnvironment('FIREBASE_IOS_APP_ID');
  static const _iosApiKey = String.fromEnvironment('FIREBASE_IOS_API_KEY');

  static FirebaseOptions? get _options {
    final appId = Platform.isIOS ? _iosAppId : _androidAppId;
    final apiKey = Platform.isIOS ? _iosApiKey : _androidApiKey;
    if (_projectId.isEmpty || _senderId.isEmpty || appId.isEmpty || apiKey.isEmpty) return null;
    return FirebaseOptions(
      apiKey: apiKey,
      appId: appId,
      messagingSenderId: _senderId,
      projectId: _projectId,
      iosBundleId: Platform.isIOS ? const String.fromEnvironment('APP_BUNDLE_ID', defaultValue: 'com.gluone.app') : null,
    );
  }

  static bool _ready = false;
  static String? _token;
  static StreamSubscription<String>? _refresh;
  static StreamSubscription<RemoteMessage>? _foreground;

  /// Shows family alerts that arrive while Glu-One is open (the system doesn't show them then).
  static final messengerKey = GlobalKey<ScaffoldMessengerState>();

  static Future<bool> _init() async {
    if (_ready) return true;
    try {
      await Firebase.initializeApp(options: _options);
      _ready = true;
    } catch (_) {
      _ready = false;
    }
    return _ready;
  }

  static Future<void> register(Account account) async {
    if (!await _init()) return;
    final fm = FirebaseMessaging.instance;
    await fm.requestPermission(alert: true, badge: true, sound: true);
    await fm.setForegroundNotificationPresentationOptions(alert: true, badge: true, sound: true);
    _foreground ??= FirebaseMessaging.onMessage.listen((m) {
      final n = m.notification;
      // iOS shows the banner itself (presentation options above); Android needs it in-app.
      if (n == null || Platform.isIOS) return;
      messengerKey.currentState?.showSnackBar(SnackBar(
        content: Text([n.title, n.body].whereType<String>().join('\n')),
        duration: const Duration(seconds: 12),
        behavior: SnackBarBehavior.floating,
      ));
    });
    if (Platform.isIOS) {
      // FCM needs the APNs token first on iOS.
      for (var i = 0; i < 5 && await fm.getAPNSToken() == null; i++) {
        await Future<void>.delayed(const Duration(seconds: 1));
      }
    }
    final token = await fm.getToken();
    if (token != null) await _send(account, token);
    await _refresh?.cancel();
    _refresh = fm.onTokenRefresh.listen((t) => unawaited(_send(account, t)));
  }

  static Future<void> _send(Account account, String token) async {
    if (!account.signedIn) return;
    _token = token;
    try {
      await account.api.post('/devices', body: {'platform': Platform.isIOS ? 'ios' : 'android', 'pushToken': token});
    } catch (_) {}
  }

  /// On sign-out: stop listening. The server deletes the session; the token is removed with it on the next send.
  static Future<void> unregisterLocal() async {
    await _refresh?.cancel();
    _refresh = null;
    if (_ready && _token != null) {
      try {
        await FirebaseMessaging.instance.deleteToken();
      } catch (_) {}
    }
    _token = null;
  }
}
