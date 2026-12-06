import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/glucose.dart';
import '../../core/stats.dart';
import '../../data/journal.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';
import 'add_entry_sheet.dart';

String mealTypeKey(MealType? t) => 'meal_${(t ?? MealType.snack).name}';

String gradeKey(MealGrade g) => 'grade_${g.name}';

Color gradeColor(BuildContext context, MealGrade g) {
  final c = context.c;
  switch (g) {
    case MealGrade.steady:
      return c.inRangeText;
    case MealGrade.moderate:
      return c.highText;
    case MealGrade.spike:
      return c.veryHighText;
  }
}

/// Meal impact: how much each meal moved glucose in the 2 hours after it.
class MealsScreen extends StatelessWidget {
  const MealsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return AppScope.watch(context, (context, app) {
      final s = context.s;
      final now = DateTime.now();
      final meals = app.journal.between(now.subtract(const Duration(days: 14)), now, kind: EntryKind.meal);
      final pts = app.cgm.points(now.subtract(const Duration(days: 15)), now);

      final responses = <MealResponse>[];
      for (final m in meals) {
        final r = MealResponse.of(pts, m.time, now);
        if (r != null && r.complete) responses.add(r);
      }

      // Group by day.
      final groups = <DateTime, List<JournalEntry>>{};
      for (final m in meals) {
        groups.putIfAbsent(DateTime(m.time.year, m.time.month, m.time.day), () => []).add(m);
      }

      return Scaffold(
        appBar: AppBar(
          title: Text(s.t('nav_meals')),
          actions: [
            IconButton(
              tooltip: s.t('log_meal'),
              icon: const Icon(Icons.add),
              onPressed: () => AddEntrySheet.show(context, EntryKind.meal),
            ),
          ],
        ),
        body: meals.isEmpty
            ? _Empty(onAdd: () => AddEntrySheet.show(context, EntryKind.meal))
            : ListView(
                padding: const EdgeInsets.only(bottom: 24),
                children: [
                  if (responses.length >= 3) _Summary(responses: responses),
                  for (final day in groups.keys)
                    Section(
                      title: _dayTitle(context, day),
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
                      child: Panel(
                        padding: EdgeInsets.zero,
                        child: Column(children: [
                          for (final (i, m) in groups[day]!.indexed) ...[
                            if (i > 0) const Divider(indent: 16, endIndent: 16),
                            MealRow(entry: m, padded: true),
                          ],
                        ]),
                      ),
                    ),
                ],
              ),
      );
    });
  }

  String _dayTitle(BuildContext context, DateTime day) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    if (day == today) return context.s.t('today');
    if (day == today.subtract(const Duration(days: 1))) return context.s.t('yesterday');
    return context.fmt.weekdayDay(day);
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.onAdd});
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(28),
      child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(context.s.t('meals_empty_title'), style: context.text.headlineSmall),
        const SizedBox(height: 8),
        Text(context.s.t('meals_empty_body'), style: context.text.bodyMedium?.copyWith(color: context.c.inkSoft)),
        const SizedBox(height: 20),
        FilledButton.icon(onPressed: onAdd, icon: const Icon(Icons.add), label: Text(context.s.t('log_meal'))),
      ]),
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary({required this.responses});
  final List<MealResponse> responses;

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final u = context.units;
    final avg = responses.map((r) => r.rise).reduce((a, b) => a + b) / responses.length;
    final steady = responses.where((r) => r.grade == MealGrade.steady).length;
    return Section(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
      child: Panel(
        child: Row(children: [
          Expanded(child: Stat(value: u.delta(avg), suffix: u.label, label: s.t('avg_rise'))),
          Expanded(child: Stat(value: '$steady/${responses.length}', label: s.t('steady_meals'), color: context.c.inRangeText)),
        ]),
      ),
    );
  }
}

/// One meal with its 2-hour response curve and rise.
class MealRow extends StatelessWidget {
  const MealRow({super.key, required this.entry, this.padded = false});
  final JournalEntry entry;
  final bool padded;

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final now = DateTime.now();
    final pts = app.cgm.points(entry.time.subtract(const Duration(minutes: 30)), entry.time.add(const Duration(hours: 2)));
    final r = MealResponse.of(pts, entry.time, now);
    final s = context.s;
    final u = context.units;
    final title = entry.title.isEmpty ? s.t(mealTypeKey(entry.mealType)) : entry.title;

    Widget trailing;
    if (r == null) {
      trailing = Text(s.t('no_data'), style: context.text.labelSmall);
    } else {
      trailing = Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Text('${u.delta(r.rise)} ${u.label}',
            style: context.text.titleSmall?.copyWith(color: gradeColor(context, r.grade)), textDirection: TextDirection.ltr),
        Text(r.complete ? s.t(gradeKey(r.grade)) : s.t('in_progress'), style: context.text.labelSmall),
      ]);
    }

    return InkWell(
      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => MealDetailScreen(entry: entry))),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: padded ? 16 : 0, vertical: 12),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: context.text.bodyLarge, maxLines: 1, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 2),
              Text('${context.fmt.time(entry.time)}   ${s.t(mealTypeKey(entry.mealType))}', style: context.text.labelSmall),
            ]),
          ),
          const SizedBox(width: 10),
          MealCurve(response: r, meal: entry.time, targets: context.targets),
          const SizedBox(width: 12),
          SizedBox(width: 92, child: Align(alignment: AlignmentDirectional.centerEnd, child: trailing)),
        ]),
      ),
    );
  }
}

class MealDetailScreen extends StatelessWidget {
  const MealDetailScreen({super.key, required this.entry});
  final JournalEntry entry;

  @override
  Widget build(BuildContext context) {
    return AppScope.watch(context, (context, app) {
      final s = context.s;
      final u = context.units;
      final from = entry.time.subtract(const Duration(minutes: 30));
      final to = entry.time.add(const Duration(hours: 3));
      final pts = app.cgm.points(from, to);
      final r = MealResponse.of(pts, entry.time, DateTime.now());
      final title = entry.title.isEmpty ? s.t(mealTypeKey(entry.mealType)) : entry.title;
      return Scaffold(
        appBar: AppBar(title: Text(title), actions: [
          IconButton(
            tooltip: s.t('delete'),
            icon: const Icon(Icons.delete_outline),
            onPressed: () async {
              await app.journal.remove(entry.id);
              if (context.mounted) Navigator.of(context).pop();
            },
          ),
        ]),
        body: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
            child: Text('${context.fmt.weekdayDay(entry.time)}, ${context.fmt.time(entry.time)}', style: context.text.bodySmall),
          ),
          Section(
            child: Panel(
              padding: const EdgeInsets.fromLTRB(12, 14, 8, 10),
              child: GlucoseChart(
                points: pts,
                from: from,
                to: to,
                targets: context.targets,
                units: u,
                hourLabel: context.fmt.hour,
                timeLabel: context.fmt.time,
                markers: [ChartMarker(entry.time, 'meal')],
                height: 220,
              ),
            ),
          ),
          if (r == null)
            Section(child: Notice(text: s.t('meal_no_data')))
          else
            Section(
              title: r.complete ? s.t(gradeKey(r.grade)) : s.t('in_progress'),
              child: Panel(
                child: Column(children: [
                  Row(children: [
                    Expanded(child: Stat(value: u.delta(r.rise), suffix: u.label, label: s.t('rise'), color: gradeColor(context, r.grade))),
                    Expanded(child: Stat(value: u.value(r.peak), suffix: u.label, label: s.t('peak'))),
                  ]),
                  const SizedBox(height: 16),
                  Row(children: [
                    Expanded(child: Stat(value: u.value(r.baseline), suffix: u.label, label: s.t('before_meal'))),
                    Expanded(
                        child: Stat(
                            value: '${r.peakAt.difference(entry.time).inMinutes}',
                            suffix: s.t('min_short'),
                            label: s.t('time_to_peak'))),
                  ]),
                ]),
              ),
            ),
          if (entry.carbs != null || entry.note.isNotEmpty)
            Section(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (entry.carbs != null) Text(s.t('carbs_value', {'g': entry.carbs!}), style: context.text.bodyMedium),
                if (entry.note.isNotEmpty) ...[const SizedBox(height: 6), Text(entry.note, style: context.text.bodyMedium)],
              ]),
            ),
          Section(child: Text(s.t('grade_explainer'), style: context.text.bodySmall)),
        ]),
      );
    });
  }
}
