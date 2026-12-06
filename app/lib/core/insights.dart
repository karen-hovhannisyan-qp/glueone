import '../data/journal.dart';
import 'glucose.dart';
import 'stats.dart';

/// A short, factual observation from the user's own data. Insights describe patterns; they never give dosing
/// advice, and they point to the care team when something needs a clinical decision.
class Insight {
  const Insight(this.key, [this.args = const {}, this.kind = InsightKind.pattern]);
  final String key;
  final Map<String, Object> args;
  final InsightKind kind;
}

enum InsightKind { praise, pattern, caution }

List<Insight> buildInsights({
  required List<GPoint> week,
  required List<GPoint> previousWeek,
  required List<JournalEntry> journal,
  required Targets targets,
  required Units units,
  required DateTime now,
}) {
  final out = <Insight>[];
  if (week.length < 100) return out;

  final meals = journal.where((e) => e.kind == EntryKind.meal).toList();
  final walks = journal.where((e) => e.kind == EntryKind.activity).toList();

  // 1. Walking after meals.
  final withWalk = <int>[], without = <int>[];
  for (final m in meals) {
    final r = MealResponse.of(week, m.time, now);
    if (r == null || !r.complete) continue;
    final walked = walks.any((w) => w.time.isAfter(m.time) && w.time.difference(m.time).inMinutes <= 60);
    (walked ? withWalk : without).add(r.rise);
  }
  if (withWalk.length >= 2 && without.length >= 2) {
    final a = withWalk.reduce((x, y) => x + y) / withWalk.length;
    final b = without.reduce((x, y) => x + y) / without.length;
    if (b - a >= 10) out.add(Insight('insight_walk', {'n': units.value(b - a), 'u': units.label}, InsightKind.praise));
  }

  // 2. Biggest meal rise this week.
  JournalEntry? worst;
  var worstRise = 0;
  for (final m in meals) {
    final r = MealResponse.of(week, m.time, now);
    if (r != null && r.complete && r.rise > worstRise) {
      worstRise = r.rise;
      worst = m;
    }
  }
  if (worst != null && worstRise > 60) {
    out.add(Insight('insight_biggest_meal', {'meal': worst.title, 'n': units.delta(worstRise), 'u': units.label}));
  }

  // 3. Overnight lows (00:00–06:00).
  final nights = <String>{};
  for (final p in week) {
    if (p.time.hour < 6 && p.mgdl < targets.low) nights.add('${p.time.month}-${p.time.day}');
  }
  if (nights.length >= 2) out.add(Insight('insight_night_lows', {'n': nights.length}, InsightKind.caution));

  // 4. Dawn rise (03:00 → 08:00).
  final dawn = <double>[];
  for (var d = 1; d <= 7; d++) {
    final day = DateTime(now.year, now.month, now.day).subtract(Duration(days: d));
    final early = week.where((p) => p.time.isAfter(day.add(const Duration(hours: 3))) && p.time.isBefore(day.add(const Duration(hours: 4))));
    final late = week.where((p) => p.time.isAfter(day.add(const Duration(hours: 7))) && p.time.isBefore(day.add(const Duration(hours: 7, minutes: 30))));
    if (early.isEmpty || late.isEmpty) continue;
    double mean(Iterable<GPoint> x) => x.map((p) => p.mgdl).reduce((a, b) => a + b) / x.length;
    dawn.add(mean(late) - mean(early));
  }
  if (dawn.length >= 3) {
    final avg = dawn.reduce((a, b) => a + b) / dawn.length;
    if (avg >= 20) out.add(Insight('insight_dawn', {'n': units.delta(avg), 'u': units.label}));
  }

  // 5. Week-over-week time in range.
  if (previousWeek.length >= 100) {
    final now7 = GlucoseStats.of(week, targets).inRange;
    final prev7 = GlucoseStats.of(previousWeek, targets).inRange;
    final diff = (now7 - prev7).round();
    if (diff >= 3) out.add(Insight('insight_tir_up', {'n': diff}, InsightKind.praise));
    if (diff <= -3) out.add(Insight('insight_tir_down', {'n': -diff}));
  }

  return out;
}
