import 'package:flutter/material.dart';

import 'theme.dart';

/// Ranges from the international consensus on time in range (Battelino et al., Diabetes Care 2019).
enum GRange { veryLow, low, inRange, high, veryHigh }

class Targets {
  const Targets({this.low = 70, this.high = 180});
  final int low;
  final int high;

  GRange classify(int mgdl) {
    if (mgdl < 54) return GRange.veryLow;
    if (mgdl < low) return GRange.low;
    if (mgdl <= high) return GRange.inRange;
    if (mgdl <= 250) return GRange.high;
    return GRange.veryHigh;
  }
}

Color rangeColor(GluColors c, GRange r, {bool asText = false}) {
  switch (r) {
    case GRange.veryLow:
      return c.veryLow;
    case GRange.low:
      return asText ? c.lowText : c.low;
    case GRange.inRange:
      return asText ? c.inRangeText : c.inRange;
    case GRange.high:
      return asText ? c.highText : c.high;
    case GRange.veryHigh:
      return asText ? c.veryHighText : c.veryHigh;
  }
}

/// mg/dL ↔ mmol/L (SDK guide §3.5.1: mmol/L × 18 = mg/dL).
class Units {
  const Units(this.mmol);
  final bool mmol;

  String value(num mgdl) => mmol ? (mgdl / 18).toStringAsFixed(1) : mgdl.round().toString();

  /// A difference (e.g. a meal rise). Signed.
  String delta(num mgdl) {
    final v = mmol ? (mgdl / 18).toStringAsFixed(1) : mgdl.round().toString();
    return mgdl > 0 ? '+$v' : v;
  }

  String get label => mmol ? 'mmol/L' : 'mg/dL';

  int toMgdl(double v) => mmol ? (v * 18).round() : v.round();
  double fromMgdl(int mg) => mmol ? mg / 18 : mg.toDouble();
}

/// SDK trend ids.
class Trend {
  static const riseFast = 2, rise = 1, steady = 0, fall = -1, fallFast = -2, fallFastLow = -3, none = 10;

  /// Arrow angle in radians (0 = pointing right / steady), or null when there is no trend.
  static double? angle(int t) {
    switch (t) {
      case riseFast:
        return -1.5708;
      case rise:
        return -0.7854;
      case steady:
        return 0;
      case fall:
        return 0.7854;
      case fallFast:
      case fallFastLow:
        return 1.5708;
      default:
        return null;
    }
  }

  static bool isFast(int t) => t == riseFast || t == fallFast || t == fallFastLow;

  /// Localisation key describing the trend.
  static String key(int t) {
    switch (t) {
      case riseFast:
        return 'trend_rise_fast';
      case rise:
        return 'trend_rise';
      case steady:
        return 'trend_steady';
      case fall:
        return 'trend_fall';
      case fallFast:
        return 'trend_fall_fast';
      case fallFastLow:
        return 'trend_fall_fast_low';
      default:
        return 'trend_none';
    }
  }
}

/// Localisation key for an SDK sensor error id (SDK guide §3.5.4).
String sensorErrorKey(int code) {
  switch (code) {
    case 13:
      return 'sensor_err_take_off';
    case 15:
      return 'sensor_err_touch';
    case 103:
      return 'sensor_err_current_small';
    case 16:
      return 'sensor_err_water';
    case 11:
      return 'sensor_err_noise';
    case 12:
      return 'sensor_err_sensitivity';
    case 14:
      return 'sensor_err_breakage';
    default:
      return 'sensor_err_generic';
  }
}

/// Errors after which the SDK guide says the sensor should be ended.
bool sensorErrorRequiresEnd(int code) => code == 11 || code == 12 || code == 14;
