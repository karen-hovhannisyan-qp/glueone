import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'ar.dart';
import 'ckb.dart';
import 'en.dart';

const supportedLanguages = ['en', 'ar', 'ckb'];

/// App strings. `S.of(context).t('key', {'n': 3})` replaces `{n}`. Missing keys fall back to English.
class S {
  S(this.lang) : _map = _tables[lang] ?? en;

  final String lang;
  final Map<String, String> _map;

  static const _tables = {'en': en, 'ar': ar, 'ckb': ckb};

  static S of(BuildContext context) => Localizations.of<S>(context, S) ?? S('en');

  bool get isRtl => lang != 'en';

  String t(String key, [Map<String, Object> args = const {}]) {
    var s = _map[key] ?? en[key] ?? key;
    args.forEach((k, v) => s = s.replaceAll('{$k}', '$v'));
    return s;
  }

  /// Strings the native alert engine needs (notifications are posted natively, also with the app closed).
  Map<String, String> nativeStrings() {
    const keys = [
      'app_name', 'unit_mgdl', 'unit_mmol', 'channel_status', 'channel_alerts', 'channel_urgent',
      'alert_urgent_low_title', 'alert_urgent_low_body', 'alert_low_title', 'alert_low_body',
      'alert_high_title', 'alert_high_body', 'alert_signal_title', 'alert_signal_body',
      'sensor_err_title', 'sensor_err_take_off', 'sensor_err_touch', 'sensor_err_current_small',
      'sensor_err_water', 'sensor_err_noise', 'sensor_err_sensitivity', 'sensor_err_breakage',
      'sensor_end_title', 'sensor_end_expired', 'sensor_end_reset', 'sensor_end_user',
      'state_connected', 'state_connecting', 'state_searching', 'state_bt_off', 'state_permission',
      'state_no_sensor', 'just_now', 'min_ago',
    ];
    return {for (final k in keys) k: t(k)};
  }

  static const Map<String, String> languageNames = {'en': 'English', 'ar': 'العربية', 'ckb': 'کوردی'};
}

class SDelegate extends LocalizationsDelegate<S> {
  const SDelegate();
  @override
  bool isSupported(Locale locale) => supportedLanguages.contains(locale.languageCode);
  @override
  Future<S> load(Locale locale) => SynchronousFuture(S(locale.languageCode));
  @override
  bool shouldReload(SDelegate old) => false;
}

// ---------------------------------------------------------------------------------------------------------------
// Sorani Kurdish (ckb) is not covered by flutter_localizations. These delegates must come BEFORE the Global*
// delegates: Material/Cupertino strings fall back to Arabic, and text direction is forced to RTL.

class _RtlWidgetsLocalizations extends DefaultWidgetsLocalizations {
  const _RtlWidgetsLocalizations();
  @override
  TextDirection get textDirection => TextDirection.rtl;
}

class CkbWidgetsDelegate extends LocalizationsDelegate<WidgetsLocalizations> {
  const CkbWidgetsDelegate();
  @override
  bool isSupported(Locale locale) => locale.languageCode == 'ckb';
  @override
  Future<WidgetsLocalizations> load(Locale locale) => SynchronousFuture(const _RtlWidgetsLocalizations());
  @override
  bool shouldReload(CkbWidgetsDelegate old) => false;
}

class CkbMaterialDelegate extends LocalizationsDelegate<MaterialLocalizations> {
  const CkbMaterialDelegate();
  @override
  bool isSupported(Locale locale) => locale.languageCode == 'ckb';
  @override
  Future<MaterialLocalizations> load(Locale locale) => GlobalMaterialLocalizations.delegate.load(const Locale('ar'));
  @override
  bool shouldReload(CkbMaterialDelegate old) => false;
}

class CkbCupertinoDelegate extends LocalizationsDelegate<CupertinoLocalizations> {
  const CkbCupertinoDelegate();
  @override
  bool isSupported(Locale locale) => locale.languageCode == 'ckb';
  @override
  Future<CupertinoLocalizations> load(Locale locale) => GlobalCupertinoLocalizations.delegate.load(const Locale('ar'));
  @override
  bool shouldReload(CkbCupertinoDelegate old) => false;
}

const localizationDelegates = <LocalizationsDelegate<dynamic>>[
  SDelegate(),
  CkbWidgetsDelegate(),
  CkbMaterialDelegate(),
  CkbCupertinoDelegate(),
  GlobalMaterialLocalizations.delegate,
  GlobalWidgetsLocalizations.delegate,
  GlobalCupertinoLocalizations.delegate,
];
