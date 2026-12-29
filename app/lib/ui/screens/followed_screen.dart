import 'dart:async';

import 'package:flutter/material.dart';

import '../../cloud/api.dart';
import '../../core/glucose.dart';
import '../../core/stats.dart';
import '../widgets/charts.dart';
import '../widgets/cloud_widgets.dart';
import '../widgets/common.dart';

/// A person you follow: their latest glucose and the last 24 hours, refreshed every minute.
class FollowedScreen extends StatefulWidget {
  const FollowedScreen({super.key, required this.person});
  final Map<String, dynamic> person;

  static Future<void> open(BuildContext context, Map<String, dynamic> person) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => FollowedScreen(person: person)));

  @override
  State<FollowedScreen> createState() => _FollowedScreenState();
}

class _FollowedScreenState extends State<FollowedScreen> {
  List<GPoint> _points = [];
  int? _trend;
  bool _alerts = true;
  /// They withdrew consent to storing health data: nothing is shown until they give it again.
  late bool _paused = widget.person['paused'] == true;
  String? _error;
  Timer? _timer;

  String get _ownerId => widget.person['ownerId'] as String;

  @override
  void initState() {
    super.initState();
    _alerts = widget.person['alerts'] != false;
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final now = DateTime.now();
    try {
      final r = await context.app.account.api.get('/following/$_ownerId/readings', query: {
        'from': '${now.subtract(const Duration(hours: 24)).millisecondsSinceEpoch}',
        'to': '${now.millisecondsSinceEpoch}',
      });
      final list = (r['readings'] as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
      if (!mounted) return;
      setState(() {
        _error = null;
        _paused = false;
        _points = [for (final x in list) GPoint(DateTime.fromMillisecondsSinceEpoch(x['t'] as int), x['mgdl'] as int)];
        _trend = list.isEmpty ? null : list.last['trend'] as int?;
      });
    } catch (e) {
      if (!mounted) return;
      if (e is ApiException && e.code == 'consent_withdrawn') {
        setState(() {
          _error = null;
          _paused = true;
          _points = [];
          _trend = null;
        });
      } else {
        setState(() => _error = cloudError(context.s, e));
      }
    }
  }

  Future<void> _setAlerts(bool v) async {
    setState(() => _alerts = v);
    try {
      await context.app.account.api.patch('/following/${widget.person['shareId']}', body: {'alerts': v});
    } catch (e) {
      if (mounted) setState(() => _alerts = !v);
    }
  }

  Future<void> _unfollow() async {
    final s = context.s;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: Text(s.t('follow_unfollow_q', {'name': widget.person['name'] ?? ''})),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(s.t('cancel'))),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(s.t('follow_unfollow'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await context.app.account.api.delete('/following/${widget.person['shareId']}');
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) setState(() => _error = cloudError(context.s, e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final c = context.c;
    final u = context.units;
    final now = DateTime.now();
    final last = _points.isEmpty ? null : _points.last;
    final range = last == null ? null : context.targets.classify(last.mgdl);
    final fresh = last != null && now.difference(last.time).inMinutes <= 15;
    return Scaffold(
      appBar: AppBar(title: Text((widget.person['name'] as String?) ?? '')),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.only(bottom: 32), children: [
          if (_error != null) Padding(padding: const EdgeInsets.fromLTRB(20, 12, 20, 0), child: Notice(text: _error!, tone: NoticeTone.danger)),
          if (_paused)
            Padding(padding: const EdgeInsets.fromLTRB(20, 16, 20, 12), child: Notice(text: s.t('follow_paused_body'), tone: NoticeTone.warn))
          else ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
              child: Panel(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                    Text(last == null ? '—' : u.value(last.mgdl),
                        textDirection: TextDirection.ltr,
                        style: context.text.displayMedium?.copyWith(color: range == null || !fresh ? c.muted : rangeColor(c, range, asText: true))),
                    const SizedBox(width: 8),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(u.label, style: context.text.labelSmall),
                    ),
                    const SizedBox(width: 10),
                    if (_trend != null && fresh) Padding(padding: const EdgeInsets.only(bottom: 8), child: TrendArrow(trend: _trend!, color: c.inkSoft)),
                  ]),
                  const SizedBox(height: 6),
                  Text(last == null ? s.t('follow_no_data') : s.t('updated_ago', {'ago': agoText(context, last.time)}), style: context.text.bodyMedium?.copyWith(color: c.inkSoft)),
                  if (last != null && !fresh) ...[const SizedBox(height: 10), Notice(text: s.t('follow_stale'), tone: NoticeTone.warn)],
                ]),
              ),
            ),
            Section(
              title: s.t('last_hours', {'h': 24}),
              child: Panel(
                padding: const EdgeInsets.fromLTRB(8, 16, 8, 8),
                child: GlucoseChart(
                  points: _points,
                  from: now.subtract(const Duration(hours: 24)),
                  to: now,
                  targets: context.targets,
                  units: u,
                  hourLabel: context.fmt.hour,
                  timeLabel: context.fmt.time,
                ),
              ),
            ),
          ],
          SwitchListTile(
            secondary: const Icon(Icons.notifications_active_outlined),
            title: Text(s.t('follow_alerts')),
            subtitle: Text(s.t('follow_alerts_body')),
            value: _alerts,
            onChanged: _setAlerts,
          ),
          ListTile(
            leading: Icon(Icons.person_remove_outlined, color: c.lowText),
            title: Text(s.t('follow_unfollow'), style: TextStyle(color: c.lowText)),
            onTap: _unfollow,
          ),
        ]),
      ),
    );
  }
}
