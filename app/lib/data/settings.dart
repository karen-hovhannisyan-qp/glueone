import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/glucose.dart';

/// User preferences, persisted with SharedPreferences.
class AppSettings extends ChangeNotifier {
  AppSettings._(this._p);

  static Future<AppSettings> load() async => AppSettings._(await SharedPreferences.getInstance());

  final SharedPreferences _p;

  String get language => _p.getString('language') ?? 'en';
  bool get mmol => _p.getBool('mmol') ?? false;
  bool get use24h => _p.getBool('use24h') ?? false;
  ThemeMode get themeMode => ThemeMode.values[(_p.getInt('themeMode') ?? 0).clamp(0, 2).toInt()];

  /// Target range for time-in-range (consensus default 70–180 mg/dL).
  int get targetLow => _p.getInt('targetLow') ?? 70;
  int get targetHigh => _p.getInt('targetHigh') ?? 180;
  Targets get targets => Targets(low: targetLow, high: targetHigh);
  Units get units => Units(mmol);

  /// Alerts (defaults from the Yuwell alarm spec: low 70, high 200; urgent low 55).
  bool get alertsEnabled => _p.getBool('alertsEnabled') ?? true;
  int get lowAlert => _p.getInt('lowAlert') ?? 70;
  int get highAlert => _p.getInt('highAlert') ?? 200;
  int get urgentLowAlert => _p.getInt('urgentLowAlert') ?? 55;
  int get signalLossMinutes => _p.getInt('signalLossMinutes') ?? 20;

  String get name => _p.getString('name') ?? '';
  String get diabetesType => _p.getString('diabetesType') ?? 'type2';
  String get contact => _p.getString('contact') ?? '';

  /// The Glu-One server (server/api): accounts, cloud backup, sharing, subscriptions and sensor verification.
  /// Store builds set it at build time (--dart-define=GLUONE_SERVER_URL=https://...), which then always wins.
  String get serverUrl {
    const preset = String.fromEnvironment('GLUONE_SERVER_URL');
    return preset.isNotEmpty ? preset : (_p.getString('serverUrl') ?? '');
  }

  /// Demo mode simulates a sensor (used on the iOS simulator and for showing the app without hardware).
  bool get demoMode => _p.getBool('demoMode') ?? false;
  bool get onboarded => _p.getBool('onboarded') ?? false;

  Future<void> _set(Future<bool> Function() write) async {
    await write();
    notifyListeners();
  }

  Future<void> setLanguage(String v) => _set(() => _p.setString('language', v));
  Future<void> setMmol(bool v) => _set(() => _p.setBool('mmol', v));
  Future<void> setUse24h(bool v) => _set(() => _p.setBool('use24h', v));
  Future<void> setThemeMode(ThemeMode v) => _set(() => _p.setInt('themeMode', v.index));
  Future<void> setTargets(int low, int high) async {
    await _p.setInt('targetLow', low);
    await _set(() => _p.setInt('targetHigh', high));
  }

  Future<void> setAlertsEnabled(bool v) => _set(() => _p.setBool('alertsEnabled', v));
  Future<void> setLowAlert(int v) => _set(() => _p.setInt('lowAlert', v));
  Future<void> setHighAlert(int v) => _set(() => _p.setInt('highAlert', v));
  Future<void> setUrgentLowAlert(int v) => _set(() => _p.setInt('urgentLowAlert', v));
  Future<void> setSignalLossMinutes(int v) => _set(() => _p.setInt('signalLossMinutes', v));
  Future<void> setName(String v) => _set(() => _p.setString('name', v));
  Future<void> setDiabetesType(String v) => _set(() => _p.setString('diabetesType', v));
  Future<void> setContact(String v) => _set(() => _p.setString('contact', v));
  Future<void> setServerUrl(String v) => _set(() => _p.setString('serverUrl', v.trim()));
  Future<void> setDemoMode(bool v) => _set(() => _p.setBool('demoMode', v));
  Future<void> setOnboarded(bool v) => _set(() => _p.setBool('onboarded', v));
}
