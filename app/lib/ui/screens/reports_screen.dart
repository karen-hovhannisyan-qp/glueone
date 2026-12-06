import 'dart:io';

import 'package:flutter/material.dart';
import 'package:gluone_sdk/gluone_sdk.dart';

import '../../app.dart';
import '../../core/stats.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';

/// Standard CGM report (AGP layout): time in ranges, key metrics, glucose profile, daily balance scores.
class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  int _days = 14;
  bool _exporting = false;

  @override
  Widget build(BuildContext context) {
    return AppScope.watch(context, (context, app) {
      final s = context.s;
      final c = context.c;
      final u = context.units;
      final t = context.targets;
      final now = DateTime.now();
      final from = now.subtract(Duration(days: _days));
      final pts = app.cgm.points(from, now);
      final stats = GlucoseStats.of(pts, t, period: Duration(days: _days));

      return Scaffold(
        appBar: AppBar(title: Text(s.t('nav_reports')), actions: [
          IconButton(
            tooltip: s.t('share_report'),
            icon: _exporting ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.ios_share),
            onPressed: pts.isEmpty || _exporting ? null : () => _export(context, pts, stats, from, now),
          ),
        ]),
        body: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(children: [
              Expanded(child: Text(context.fmt.range(from, now), style: context.text.bodySmall)),
              for (final d in [7, 14, 30])
                Padding(
                  padding: const EdgeInsetsDirectional.only(start: 6),
                  child: ChoiceChip(label: Text(s.t('days_short', {'d': d})), selected: _days == d, onSelected: (_) => setState(() => _days = d)),
                ),
            ]),
          ),
          if (stats.isEmpty)
            Section(child: Notice(text: s.t('no_data_window')))
          else ...[
            Section(
              title: s.t('time_in_ranges'),
              child: Panel(child: _RangeTable(stats: stats)),
            ),
            Section(
              title: s.t('key_metrics'),
              child: Panel(
                child: Column(children: [
                  Row(children: [
                    Expanded(child: Stat(value: u.value(stats.mean), suffix: u.label, label: s.t('average'))),
                    Expanded(child: Stat(value: '${stats.gmi.toStringAsFixed(1)}%', label: s.t('gmi'))),
                  ]),
                  const SizedBox(height: 16),
                  Row(children: [
                    Expanded(
                        child: Stat(
                            value: '${stats.cv.toStringAsFixed(0)}%',
                            label: s.t(stats.cv <= 36 ? 'cv_stable' : 'cv_unstable'),
                            color: stats.cv <= 36 ? c.inRangeText : c.highText)),
                    Expanded(child: Stat(value: '${stats.coverage.round()}%', label: s.t('sensor_active'))),
                  ]),
                  const SizedBox(height: 14),
                  Text(s.t('gmi_explainer'), style: context.text.bodySmall),
                ]),
              ),
            ),
            Section(
              title: s.t('glucose_profile'),
              child: Panel(
                padding: const EdgeInsets.fromLTRB(12, 16, 8, 12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  AgpChart(profile: AgpProfile.of(pts), targets: t, units: u, hourLabel: context.fmt.hour),
                  const SizedBox(height: 10),
                  Padding(
                    padding: const EdgeInsetsDirectional.only(start: 4),
                    child: Text(s.t('agp_explainer'), style: context.text.bodySmall),
                  ),
                ]),
              ),
            ),
            Section(
              title: s.t('daily_scores'),
              child: Panel(child: _DailyScores(days: _days)),
            ),
          ],
        ]),
      );
    });
  }

  Future<void> _export(BuildContext context, List<GPoint> pts, GlucoseStats st, DateTime from, DateTime to) async {
    setState(() => _exporting = true);
    final s = context.s;
    final u = context.units;
    final fmt = context.fmt;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final dir = await GluOneSdk.instance.cacheDir();
      if (dir == null) throw Exception('no cache dir');
      final b = StringBuffer()
        ..writeln('# ${s.t('report_title')} ${fmt.range(from, to)}')
        ..writeln('# ${s.t('in_range')}: ${st.inRange.toStringAsFixed(1)}%, ${s.t('average')}: ${u.value(st.mean)} ${u.label}, '
            '${s.t('gmi')}: ${st.gmi.toStringAsFixed(1)}%, CV: ${st.cv.toStringAsFixed(1)}%')
        ..writeln('time,glucose_mgdl,glucose_mmol');
      for (final p in pts) {
        b.writeln('${p.time.toIso8601String()},${p.mgdl},${(p.mgdl / 18).toStringAsFixed(1)}');
      }
      final file = File('$dir/gluone-glucose-${to.millisecondsSinceEpoch}.csv');
      await file.writeAsString(b.toString());
      final ok = await GluOneSdk.instance.shareFile(file.path, mime: 'text/csv', title: s.t('share_report'));
      if (!ok) messenger.showSnackBar(SnackBar(content: Text(s.t('share_failed'))));
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(s.t('share_failed'))));
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }
}

class _RangeTable extends StatelessWidget {
  const _RangeTable({required this.stats});
  final GlucoseStats stats;

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final c = context.c;
    final u = context.units;
    final t = context.targets;
    String perDay(double pct) {
      final m = (pct / 100 * 24 * 60).round();
      return s.t('per_day', {'t': m >= 60 ? s.t('duration_hm', {'h': m ~/ 60, 'm': m % 60}) : s.t('duration_m', {'m': m})});
    }

    final rows = [
      (s.t('range_very_high'), '>${u.value(250)}', stats.veryHigh, c.veryHigh),
      (s.t('range_high'), '${u.value(t.high + 1)}–${u.value(250)}', stats.high, c.high),
      (s.t('range_in'), '${u.value(t.low)}–${u.value(t.high)}', stats.inRange, c.inRange),
      (s.t('range_low'), '${u.value(54)}–${u.value(t.low - 1)}', stats.low, c.low),
      (s.t('range_very_low'), '<${u.value(54)}', stats.veryLow, c.veryLow),
    ];
    return Column(children: [
      TirBar(stats: stats, height: 18),
      const SizedBox(height: 14),
      for (final (label, range, pct, color) in rows)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(children: [
            Container(width: 10, height: 10, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3))),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(label, style: context.text.bodyMedium),
                Text('$range ${u.label}   ${perDay(pct)}', style: context.text.labelSmall, textDirection: TextDirection.ltr),
              ]),
            ),
            Text('${pct.toStringAsFixed(pct < 10 && pct > 0 ? 1 : 0)}%', style: context.text.titleMedium, textDirection: TextDirection.ltr),
          ]),
        ),
      const SizedBox(height: 8),
      Text(s.t('targets_explainer'), style: context.text.bodySmall),
    ]);
  }
}

class _DailyScores extends StatelessWidget {
  const _DailyScores({required this.days});
  final int days;

  @override
  Widget build(BuildContext context) {
    final cgm = context.app.cgm;
    final c = context.c;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final rows = <Widget>[];
    for (var d = 0; d < days; d++) {
      final day = today.subtract(Duration(days: d));
      final pts = cgm.points(day, day.add(const Duration(days: 1)));
      if (pts.length < 40) continue;
      final st = GlucoseStats.of(pts, context.targets);
      final score = balanceScore(st, countSpikes(pts));
      rows.add(Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(children: [
          SizedBox(width: 110, child: Text(d == 0 ? context.s.t('today') : context.fmt.weekdayDay(day), style: context.text.labelMedium)),
          Expanded(
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: score / 100,
                  minHeight: 8,
                  backgroundColor: c.line,
                  color: score >= 80 ? c.inRangeText : (score >= 60 ? c.brand : c.highText),
                ),
              ),
            ),
          ),
          SizedBox(width: 40, child: Text('$score', textAlign: TextAlign.end, style: context.text.titleSmall)),
        ]),
      ));
    }
    if (rows.isEmpty) return Text(context.s.t('no_data_window'), style: context.text.bodySmall);
    return Column(children: [
      ...rows,
      const SizedBox(height: 10),
      Text(context.s.t('score_explainer'), style: context.text.bodySmall),
    ]);
  }
}
