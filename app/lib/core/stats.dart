import 'dart:math' as math;

import 'glucose.dart';

/// A valid glucose sample (value present).
class GPoint {
  const GPoint(this.time, this.mgdl);
  final DateTime time;
  final int mgdl;
}

/// Standard CGM summary metrics (consensus definitions).
class GlucoseStats {
  GlucoseStats._({
    required this.count,
    required this.mean,
    required this.sd,
    required this.veryLow,
    required this.low,
    required this.inRange,
    required this.high,
    required this.veryHigh,
    required this.coverage,
    required this.min,
    required this.max,
  });

  factory GlucoseStats.of(List<GPoint> points, Targets t, {Duration? period}) {
    if (points.isEmpty) {
      return GlucoseStats._(
          count: 0, mean: 0, sd: 0, veryLow: 0, low: 0, inRange: 0, high: 0, veryHigh: 0, coverage: 0, min: 0, max: 0);
    }
    var sum = 0.0;
    var mn = 1 << 30, mx = 0;
    final buckets = List<int>.filled(5, 0);
    for (final p in points) {
      sum += p.mgdl;
      mn = math.min(mn, p.mgdl);
      mx = math.max(mx, p.mgdl);
      buckets[t.classify(p.mgdl).index]++;
    }
    final mean = sum / points.length;
    var sq = 0.0;
    for (final p in points) {
      sq += (p.mgdl - mean) * (p.mgdl - mean);
    }
    final sd = points.length > 1 ? math.sqrt(sq / (points.length - 1)) : 0.0;
    final n = points.length.toDouble();
    final expected = period == null ? n : period.inMinutes / 3.0;
    return GlucoseStats._(
      count: points.length,
      mean: mean,
      sd: sd,
      veryLow: buckets[0] * 100 / n,
      low: buckets[1] * 100 / n,
      inRange: buckets[2] * 100 / n,
      high: buckets[3] * 100 / n,
      veryHigh: buckets[4] * 100 / n,
      coverage: expected <= 0 ? 0 : math.min(100, n * 100 / expected),
      min: mn,
      max: mx,
    );
  }

  final int count;
  final double mean;
  final double sd;

  /// Percent of readings in each range.
  final double veryLow, low, inRange, high, veryHigh;

  /// Percent of expected readings actually received (sensor wear time).
  final double coverage;
  final int min, max;

  bool get isEmpty => count == 0;

  /// Coefficient of variation, %. ≤ 36 % is considered stable.
  double get cv => mean == 0 ? 0 : sd / mean * 100;

  /// Glucose management indicator, % (Bergenstal 2018): 3.31 + 0.02392 × mean mg/dL.
  double get gmi => 3.31 + 0.02392 * mean;

  double get below => veryLow + low;
  double get above => high + veryHigh;
}

/// Response of glucose to one meal (the Sugarfit-style "meal impact").
class MealResponse {
  const MealResponse({
    required this.baseline,
    required this.peak,
    required this.peakAt,
    required this.complete,
    required this.points,
  });

  final int baseline;
  final int peak;
  final DateTime peakAt;

  /// false while the 2-hour window is still running.
  final bool complete;

  /// Points from 15 min before to 2 h after the meal (for the mini curve).
  final List<GPoint> points;

  int get rise => math.max(0, peak - baseline);

  MealGrade get grade => rise < 30 ? MealGrade.steady : (rise <= 60 ? MealGrade.moderate : MealGrade.spike);

  /// Baseline = mean of readings in the 20 min before the meal (or the first one after it);
  /// peak = max within 2 h. Returns null when there isn't enough data.
  static MealResponse? of(List<GPoint> all, DateTime meal, DateTime now) {
    final before = all.where((p) => !p.time.isAfter(meal) && meal.difference(p.time).inMinutes <= 20).toList();
    final window = all.where((p) => p.time.isAfter(meal) && p.time.difference(meal).inMinutes <= 120).toList();
    if (window.isEmpty) return null;
    final baseline = before.isEmpty
        ? window.first.mgdl
        : (before.map((p) => p.mgdl).reduce((a, b) => a + b) / before.length).round();
    var peak = window.first;
    for (final p in window) {
      if (p.mgdl > peak.mgdl) peak = p;
    }
    final curve = all.where((p) => p.time.isAfter(meal.subtract(const Duration(minutes: 15))) && p.time.difference(meal).inMinutes <= 120).toList();
    return MealResponse(
      baseline: baseline,
      peak: peak.mgdl,
      peakAt: peak.time,
      complete: now.difference(meal).inMinutes >= 120,
      points: curve,
    );
  }
}

enum MealGrade { steady, moderate, spike }

/// "Balance score" 0–100: the app's single daily number.
/// 60 % time in range, 20 % stability (CV), 20 % freedom from spikes, minus a penalty for time below range.
int balanceScore(GlucoseStats s, int spikes) {
  if (s.isEmpty) return 0;
  final cvScore = ((50 - s.cv) / 30 * 100).clamp(0, 100);
  final spikeScore = (100 - 15 * spikes).clamp(0, 100);
  final penalty = s.below * 3;
  return (0.6 * s.inRange + 0.2 * cvScore + 0.2 * spikeScore - penalty).round().clamp(0, 100).toInt();
}

/// Rises of more than [threshold] mg/dL within 2 h of a local low point.
int countSpikes(List<GPoint> pts, {int threshold = 50}) {
  if (pts.length < 3) return 0;
  var spikes = 0;
  var trough = pts.first;
  var inSpike = false;
  for (final p in pts) {
    if (p.time.difference(trough.time).inMinutes > 120 || p.mgdl < trough.mgdl) {
      trough = p;
      inSpike = false;
      continue;
    }
    if (!inSpike && p.mgdl - trough.mgdl > threshold) {
      spikes++;
      inSpike = true;
    }
    if (inSpike && p.mgdl - trough.mgdl < threshold / 2) {
      trough = p;
      inSpike = false;
    }
  }
  return spikes;
}

/// Ambulatory glucose profile: percentiles per 15-minute slot of the day across all days.
class AgpProfile {
  AgpProfile(this.slots);
  final List<AgpSlot?> slots; // 96 entries

  static AgpProfile of(List<GPoint> pts) {
    final buckets = List.generate(96, (_) => <int>[]);
    for (final p in pts) {
      buckets[(p.time.hour * 60 + p.time.minute) ~/ 15].add(p.mgdl);
    }
    // Smooth with neighbours so sparse slots still render a continuous profile.
    final slots = List<AgpSlot?>.generate(96, (i) {
      final v = <int>[...buckets[(i + 95) % 96], ...buckets[i], ...buckets[(i + 1) % 96]]..sort();
      if (v.length < 3) return null;
      double q(double f) {
        final pos = (v.length - 1) * f;
        final lo = pos.floor(), hi = pos.ceil();
        return v[lo] + (v[hi] - v[lo]) * (pos - lo);
      }

      return AgpSlot(q(0.05), q(0.25), q(0.5), q(0.75), q(0.95));
    });
    return AgpProfile(slots);
  }
}

class AgpSlot {
  const AgpSlot(this.p5, this.p25, this.p50, this.p75, this.p95);
  final double p5, p25, p50, p75, p95;
}
