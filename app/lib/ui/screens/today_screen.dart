import 'dart:async';

import 'package:flutter/material.dart';
import 'package:gluone_sdk/gluone_sdk.dart';

import '../../app.dart';
import '../../core/glucose.dart';
import '../../core/insights.dart';
import '../../core/stats.dart';
import '../../data/journal.dart';
import '../../main.dart' show startCgm;
import '../shell.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';
import 'add_entry_sheet.dart';
import 'meals_screen.dart';
import 'pairing_screen.dart';
import 'settings_screen.dart';
import 'sharing_screen.dart';

class TodayScreen extends StatelessWidget {
  const TodayScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return AppScope.watch(context, (context, app) {
      final s = context.s;
      final cgm = app.cgm;
      final now = DateTime.now();
      final midnight = DateTime(now.year, now.month, now.day);
      final today = cgm.points(midnight, now);
      final stats = GlucoseStats.of(today, context.targets);
      final meals = app.journal.between(midnight, now, kind: EntryKind.meal);
      final weekPts = cgm.points(now.subtract(const Duration(days: 7)), now);
      final insights = buildInsights(
        week: weekPts,
        previousWeek: cgm.points(now.subtract(const Duration(days: 14)), now.subtract(const Duration(days: 7))),
        journal: app.journal.between(now.subtract(const Duration(days: 7)), now),
        targets: context.targets,
        units: context.units,
        now: now,
      );

      return SafeArea(
        child: RefreshIndicator(
          onRefresh: cgm.reload,
          child: ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              _Header(),
              const _Hero(),
              ..._notices(context),
              if (cgm.sensor != null && !stats.isEmpty) _DaySummary(stats: stats, spikes: countSpikes(today)),
              const _Following(),
              const _QuickLog(),
              if (meals.isNotEmpty)
                Section(
                  title: s.t('today_meals'),
                  trailing: TextButton(onPressed: () => Shell.goTo(context, 2), child: Text(s.t('see_all'))),
                  child: Column(children: [for (final m in meals) MealRow(entry: m)]),
                ),
              if (insights.isNotEmpty)
                Section(
                  title: s.t('today_insights'),
                  child: Column(children: [for (final i in insights.take(3)) _InsightRow(insight: i)]),
                ),
            ],
          ),
        ),
      );
    });
  }

  List<Widget> _notices(BuildContext context) {
    final cgm = context.app.cgm;
    final s = context.s;
    final out = <Widget>[];
    void add(Widget w) => out.add(Padding(padding: const EdgeInsets.fromLTRB(20, 12, 20, 0), child: w));
    if (cgm.isDemo) add(Notice(text: s.t('demo_notice'), icon: Icons.science_outlined));
    if (cgm.state == CgmLinkState.bluetoothOff && cgm.sensor != null) {
      add(Notice(text: s.t('notice_bt_off'), tone: NoticeTone.danger, icon: Icons.bluetooth_disabled));
    }
    if (cgm.state == CgmLinkState.permissionMissing) {
      add(Notice(
        text: s.t('notice_permission'),
        tone: NoticeTone.danger,
        action: s.t('action_allow'),
        onAction: () => cgm.source?.requestPermissions(),
      ));
    }
    final w = cgm.sensorWarning;
    if (w != null) {
      add(Notice(text: s.t(sensorErrorKey(w)), tone: sensorErrorRequiresEnd(w) ? NoticeTone.danger : NoticeTone.warn, icon: Icons.healing_outlined));
    }
    return out;
  }
}

class _Header extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final h = DateTime.now().hour;
    final greet = h < 12 ? 'greet_morning' : (h < 18 ? 'greet_afternoon' : 'greet_evening');
    final name = app.settings.name;
    final sensor = app.cgm.sensor;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 8, 4),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name.isEmpty ? context.s.t(greet) : context.s.t('${greet}_name', {'name': name}), style: context.text.headlineMedium),
            const SizedBox(height: 6),
            Row(children: [
              LinkStatus(state: app.cgm.state, compact: true),
              if (sensor != null) ...[
                const SizedBox(width: 14),
                Text(context.s.t('days_left', {'d': sensor.expires.difference(DateTime.now()).inDays.clamp(0, 99)}),
                    style: context.text.labelSmall),
              ],
            ]),
          ]),
        ),
        IconButton(
          tooltip: context.s.t('settings'),
          icon: const Icon(Icons.tune),
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen())),
        ),
      ]),
    );
  }
}

/// The one bold element: last 3 h of glucose, current value at the tip.
class _Hero extends StatelessWidget {
  const _Hero();

  @override
  Widget build(BuildContext context) {
    final cgm = context.app.cgm;
    final s = context.s;
    final c = context.c;
    final u = context.units;

    if (cgm.sensor == null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
        child: Panel(
          padding: const EdgeInsets.fromLTRB(22, 26, 22, 22),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s.t('no_sensor_title'), style: context.text.headlineSmall),
            const SizedBox(height: 8),
            Text(s.t('no_sensor_body'), style: context.text.bodyMedium?.copyWith(color: c.inkSoft)),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: () => PairingScreen.open(context),
              icon: const Icon(Icons.add),
              label: Text(s.t('pair_sensor')),
            ),
            // No sensor yet: every screen can still be tried with the simulated sensor.
            TextButton(
              onPressed: () async {
                final app = context.app;
                await app.settings.setDemoMode(true);
                await startCgm(app.settings, app.cgm, app.journal);
                await app.cloud.start();
              },
              child: Text(s.t('explore_demo')),
            ),
          ]),
        ),
      );
    }

    final latest = cgm.latest;
    final current = cgm.hasCurrent ? latest : null;
    final range = current?.mgdl == null ? null : context.targets.classify(current!.mgdl!);
    final valueColor = range == null ? c.muted : rangeColor(c, range, asText: true);
    final pts = cgm.lastHours(3);

    String caption;
    if (cgm.isWarmingUp) {
      caption = s.t('warming_up', {'t': durationText(context, cgm.sensor!.warmupEnd.difference(DateTime.now()))});
    } else if (current != null) {
      caption = '${s.t(Trend.key(current.trend))}. ${s.t('updated_ago', {'ago': agoText(context, current.time)})}';
    } else if (latest != null) {
      caption = s.t('last_reading_ago', {'ago': agoText(context, latest.time)});
    } else {
      caption = s.t('waiting_first');
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
      child: Panel(
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          HeroTrace(
            points: pts,
            targets: context.targets,
            valueText: current?.mgdl == null ? '—' : u.value(current!.mgdl!),
            unitText: u.label,
            valueColor: valueColor,
            trend: current?.trend ?? Trend.none,
            hourLabel: context.fmt.hour,
          ),
          const SizedBox(height: 10),
          Text(caption, style: context.text.bodyMedium?.copyWith(color: c.inkSoft)),
          if (range == GRange.veryLow || range == GRange.low) ...[
            const SizedBox(height: 10),
            Notice(text: s.t('low_guidance'), tone: NoticeTone.danger, icon: Icons.warning_amber_rounded),
          ],
        ]),
      ),
    );
  }
}

class _DaySummary extends StatelessWidget {
  const _DaySummary({required this.stats, required this.spikes});
  final GlucoseStats stats;
  final int spikes;

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final c = context.c;
    final u = context.units;
    final score = balanceScore(stats, spikes);
    return Section(
      title: s.t('today_summary'),
      child: Panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text('$score', style: context.text.displayMedium?.copyWith(color: c.brand), textDirection: TextDirection.ltr),
            const SizedBox(width: 10),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(s.t('balance_score'), style: context.text.titleSmall),
                  Text(s.t(score >= 80 ? 'score_great' : score >= 60 ? 'score_ok' : 'score_low'), style: context.text.bodySmall),
                ]),
              ),
            ),
          ]),
          const SizedBox(height: 16),
          TirBar(stats: stats),
          const SizedBox(height: 16),
          Row(children: [
            Expanded(child: Stat(value: '${stats.inRange.round()}%', label: s.t('in_range'), color: c.inRangeText)),
            Expanded(child: Stat(value: u.value(stats.mean), suffix: u.label, label: s.t('average'))),
            Expanded(child: Stat(value: '$spikes', label: s.t('spikes'))),
          ]),
        ]),
      ),
    );
  }
}

class _QuickLog extends StatelessWidget {
  const _QuickLog();

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    Widget button(IconData icon, String label, EntryKind kind) => Expanded(
          child: OutlinedButton.icon(
            onPressed: () => AddEntrySheet.show(context, kind),
            icon: Icon(icon, size: 20),
            label: Text(label, overflow: TextOverflow.ellipsis),
            style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10)),
          ),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
      child: Row(children: [
        button(Icons.restaurant_outlined, s.t('log_meal'), EntryKind.meal),
        const SizedBox(width: 8),
        button(Icons.directions_walk, s.t('log_activity'), EntryKind.activity),
        const SizedBox(width: 8),
        button(Icons.edit_note, s.t('log_note'), EntryKind.note),
      ]),
    );
  }
}

class _InsightRow extends StatelessWidget {
  const _InsightRow({required this.insight});
  final Insight insight;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final accent = switch (insight.kind) {
      InsightKind.praise => c.inRange,
      InsightKind.pattern => c.brand,
      InsightKind.caution => c.low,
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(width: 3, decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(2))),
          const SizedBox(width: 14),
          Expanded(child: Text(context.s.t(insight.key, insight.args), style: context.text.bodyMedium)),
        ]),
      ),
    );
  }
}

/// People this account follows (family sharing), with their latest glucose, refreshed every minute. Family members
/// who use Glu-One only to follow someone see them here without a sensor of their own.
class _Following extends StatefulWidget {
  const _Following();

  @override
  State<_Following> createState() => _FollowingState();
}

class _FollowingState extends State<_Following> {
  List<Map<String, dynamic>> _people = const [];
  String? _loadedFor;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    final app = context.app;
    _loadedFor = app.account.signedIn ? app.account.userId : null;
    if (!app.account.signedIn || app.cgm.isDemo) {
      if (_people.isNotEmpty) setState(() => _people = const []);
      return;
    }
    try {
      final r = await app.account.api.get('/following');
      final list = [for (final e in (r['following'] as List? ?? const [])) Map<String, dynamic>.from(e as Map)];
      if (mounted) setState(() => _people = list);
    } catch (_) {
      // Offline: keep showing the last list.
    }
  }

  @override
  Widget build(BuildContext context) {
    final account = context.app.account;
    final who = account.signedIn ? account.userId : null;
    if (who != _loadedFor) WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    if (_people.isEmpty) return const SizedBox.shrink();
    return Section(
      title: context.s.t('share_following'),
      child: Panel(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        child: Column(children: [for (final p in _people) FollowingTile(person: p, onChanged: _load)]),
      ),
    );
  }
}
