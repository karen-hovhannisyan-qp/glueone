import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/stats.dart';
import '../../data/journal.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';
import 'meals_screen.dart';

/// Glucose over a chosen window: the last 3/6/12/24 hours, or any earlier full day.
class GlucoseScreen extends StatefulWidget {
  const GlucoseScreen({super.key});

  @override
  State<GlucoseScreen> createState() => _GlucoseScreenState();
}

class _GlucoseScreenState extends State<GlucoseScreen> {
  int _hours = 24;
  int _dayOffset = 0; // 0 = ending now; 1 = yesterday (full day); ...

  @override
  Widget build(BuildContext context) {
    return AppScope.watch(context, (context, app) {
      final s = context.s;
      final c = context.c;
      final u = context.units;
      final now = DateTime.now();
      late DateTime from, to;
      if (_dayOffset == 0) {
        to = now;
        from = now.subtract(Duration(hours: _hours));
      } else {
        final day = DateTime(now.year, now.month, now.day).subtract(Duration(days: _dayOffset));
        from = day;
        to = day.add(const Duration(days: 1));
      }
      final pts = app.cgm.points(from, to);
      final stats = GlucoseStats.of(pts, context.targets, period: to.difference(from));
      final entries = app.journal.between(from, to);
      final markers = [
        for (final e in entries)
          if (e.kind != EntryKind.note) ChartMarker(e.time, e.kind == EntryKind.meal ? 'meal' : 'activity'),
      ];
      final title = _dayOffset == 0
          ? s.t('last_hours', {'h': _hours})
          : _dayOffset == 1
              ? s.t('yesterday')
              : context.fmt.weekdayDay(from);

      return Scaffold(
        appBar: AppBar(title: Text(s.t('nav_glucose'))),
        body: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 0),
            child: Row(children: [
              IconButton(
                tooltip: s.t('previous_day'),
                icon: const Icon(Icons.chevron_left),
                onPressed: _dayOffset >= 30 ? null : () => setState(() => _dayOffset++),
              ),
              Expanded(child: Text(title, style: context.text.titleMedium, textAlign: TextAlign.center)),
              IconButton(
                tooltip: s.t('next_day'),
                icon: const Icon(Icons.chevron_right),
                onPressed: _dayOffset == 0 ? null : () => setState(() => _dayOffset--),
              ),
            ]),
          ),
          if (_dayOffset == 0)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Wrap(spacing: 8, children: [
                for (final h in [3, 6, 12, 24])
                  ChoiceChip(
                    label: Text(s.t('hours_short', {'h': h})),
                    selected: _hours == h,
                    onSelected: (_) => setState(() => _hours = h),
                  ),
              ]),
            ),
          Section(
            child: Panel(
              padding: const EdgeInsets.fromLTRB(12, 16, 8, 10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                GlucoseChart(
                  points: pts,
                  from: from,
                  to: to,
                  targets: context.targets,
                  units: u,
                  hourLabel: context.fmt.hour,
                  timeLabel: context.fmt.time,
                  markers: markers,
                  height: 260,
                ),
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsetsDirectional.only(start: 4),
                  child: Text(s.t('chart_hint'), style: context.text.labelSmall),
                ),
              ]),
            ),
          ),
          if (stats.isEmpty)
            Section(child: Notice(text: s.t('no_data_window')))
          else
            Section(
              title: s.t('in_this_window'),
              child: Panel(
                child: Column(children: [
                  TirBar(stats: stats),
                  const SizedBox(height: 16),
                  Row(children: [
                    Expanded(child: Stat(value: '${stats.inRange.round()}%', label: s.t('in_range'), color: c.inRangeText)),
                    Expanded(child: Stat(value: '${stats.above.round()}%', label: s.t('above_range'), color: c.highText)),
                    Expanded(child: Stat(value: '${stats.below.round()}%', label: s.t('below_range'), color: c.lowText)),
                  ]),
                  const SizedBox(height: 16),
                  Row(children: [
                    Expanded(child: Stat(value: u.value(stats.mean), suffix: u.label, label: s.t('average'))),
                    Expanded(child: Stat(value: '${stats.cv.round()}%', label: s.t('variability'))),
                    Expanded(child: Stat(value: '${u.value(stats.min)}–${u.value(stats.max)}', label: s.t('lowest_highest'))),
                  ]),
                ]),
              ),
            ),
          if (entries.isNotEmpty)
            Section(
              title: s.t('logged'),
              child: Panel(
                padding: EdgeInsets.zero,
                child: Column(children: [
                  for (final (i, e) in entries.indexed) ...[
                    if (i > 0) const Divider(indent: 16, endIndent: 16),
                    if (e.kind == EntryKind.meal)
                      MealRow(entry: e, padded: true)
                    else
                      ListTile(
                        leading: Icon(e.kind == EntryKind.activity ? Icons.directions_walk : Icons.edit_note),
                        title: Text(e.kind == EntryKind.activity
                            ? (e.title.isEmpty ? s.t('activity') : e.title)
                            : (e.note.isEmpty ? s.t('note') : e.note)),
                        subtitle: Text(e.kind == EntryKind.activity && e.minutes != null
                            ? '${context.fmt.time(e.time)}   ${s.t('minutes_value', {'m': e.minutes!})}'
                            : context.fmt.time(e.time)),
                      ),
                  ],
                ]),
              ),
            ),
        ]),
      );
    });
  }
}
