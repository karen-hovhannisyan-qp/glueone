import 'dart:io';

import 'package:flutter/material.dart';
import 'package:gluone_sdk/gluone_sdk.dart';

import '../../app.dart';
import '../../cgm/controller.dart';
import '../widgets/common.dart';
import 'pairing_screen.dart';

class SensorScreen extends StatelessWidget {
  const SensorScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return AppScope.watch(context, (context, app) {
      final s = context.s;
      final cgm = app.cgm;
      final sensor = cgm.sensor;
      return Scaffold(
        appBar: AppBar(title: Text(s.t('nav_sensor'))),
        body: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
          if (sensor == null) _NoSensor(lastEndReason: cgm.lastEndReason) else _Active(sensor: sensor),
          const _Tips(),
        ]),
      );
    });
  }
}

class _NoSensor extends StatelessWidget {
  const _NoSensor({this.lastEndReason});
  final String? lastEndReason;

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    return Section(
      child: Panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(s.t('no_sensor_title'), style: context.text.headlineSmall),
          const SizedBox(height: 8),
          Text(
            lastEndReason == null ? s.t('no_sensor_body') : s.t('sensor_ended_${lastEndReason == 'expired' ? 'expired' : lastEndReason == 'transmitter_reset' ? 'reset' : 'user'}'),
            style: context.text.bodyMedium?.copyWith(color: context.c.inkSoft),
          ),
          const SizedBox(height: 18),
          FilledButton.icon(onPressed: () => PairingScreen.open(context), icon: const Icon(Icons.add), label: Text(s.t('pair_sensor'))),
        ]),
      ),
    );
  }
}

class _Active extends StatelessWidget {
  const _Active({required this.sensor});
  final CgmSensor sensor;

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final c = context.c;
    final cgm = context.app.cgm;
    final now = DateTime.now();
    final total = sensor.expires.difference(sensor.bindTime);
    final elapsed = now.difference(sensor.bindTime);
    final day = (elapsed.inHours ~/ 24) + 1;
    final totalDays = (total.inHours / 24).round();
    final latest = cgm.latest;

    Widget row(String label, String value, {Color? color}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 9),
          child: Row(children: [
            Expanded(child: Text(label, style: context.text.bodyMedium?.copyWith(color: c.inkSoft))),
            Text(value, style: context.text.bodyMedium?.copyWith(color: color ?? c.ink)),
          ]),
        );

    final ssnText = switch (cgm.ssnStatus) {
      SsnStatus.verified || SsnStatus.updated => s.t('ssn_verified'),
      SsnStatus.checking => s.t('ssn_checking'),
      SsnStatus.failed => s.t('ssn_failed'),
      SsnStatus.notConfigured => s.t('ssn_not_configured'),
      SsnStatus.idle => sensor.ssnVerifiedAtMs != null ? s.t('ssn_verified') : s.t('ssn_pending'),
    };

    return Column(children: [
      Section(
        child: Panel(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s.t('sensor_serial', {'serial': sensor.serial}), style: context.text.headlineSmall, textDirection: TextDirection.ltr),
            const SizedBox(height: 6),
            LinkStatus(state: cgm.state),
            const SizedBox(height: 20),
            Text(s.t('day_of', {'d': day.clamp(1, totalDays), 'n': totalDays}), style: context.text.titleMedium),
            const SizedBox(height: 8),
            Directionality(
              textDirection: TextDirection.ltr,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(5),
                child: LinearProgressIndicator(
                  value: (elapsed.inMinutes / total.inMinutes).clamp(0.0, 1.0),
                  minHeight: 10,
                  backgroundColor: c.line,
                  color: c.brand,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(s.t('ends_in', {'t': durationText(context, sensor.expires.difference(now))}), style: context.text.bodySmall),
            if (cgm.isWarmingUp) ...[
              const SizedBox(height: 14),
              Notice(text: s.t('warming_up', {'t': durationText(context, sensor.warmupEnd.difference(now))}), icon: Icons.hourglass_top),
            ],
          ]),
        ),
      ),
      Section(
        title: s.t('details'),
        child: Panel(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
          child: Column(children: [
            row(s.t('started'), '${context.fmt.day(sensor.bindTime)}, ${context.fmt.time(sensor.bindTime)}'),
            const Divider(),
            row(s.t('ends'), '${context.fmt.day(sensor.expires)}, ${context.fmt.time(sensor.expires)}'),
            const Divider(),
            row(s.t('last_reading'), latest == null ? '—' : agoText(context, latest.time)),
            const Divider(),
            row(s.t('ssn_status'), ssnText,
                color: cgm.ssnStatus == SsnStatus.failed || cgm.ssnStatus == SsnStatus.notConfigured ? c.highText : null),
          ]),
        ),
      ),
      if (cgm.ssnStatus == SsnStatus.failed)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Notice(text: s.t('ssn_failed_body'), tone: NoticeTone.warn, action: s.t('try_again'), onAction: cgm.retrySsn),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (cgm.state != CgmLinkState.connected && cgm.state != CgmLinkState.syncing)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: OutlinedButton.icon(onPressed: cgm.reconnect, icon: const Icon(Icons.refresh), label: Text(s.t('reconnect_now'))),
            ),
          OutlinedButton.icon(
            onPressed: () => _confirmEnd(context),
            icon: Icon(Icons.stop_circle_outlined, color: c.low),
            label: Text(s.t('end_sensor'), style: TextStyle(color: c.lowText)),
          ),
        ]),
      ),
    ]);
  }

  Future<void> _confirmEnd(BuildContext context) async {
    final s = context.s;
    var lost = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: Text(s.t('end_sensor_q')),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s.t('end_sensor_body')),
            const SizedBox(height: 12),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: lost,
              onChanged: (v) => setState(() => lost = v ?? false),
              title: Text(s.t('sensor_lost')),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(s.t('cancel'))),
            FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: Text(s.t('end_sensor'))),
          ],
        ),
      ),
    );
    if (ok == true && context.mounted) await context.app.cgm.endSensor(force: lost);
  }
}

class _Tips extends StatefulWidget {
  const _Tips();

  @override
  State<_Tips> createState() => _TipsState();
}

class _TipsState extends State<_Tips> {
  bool? _batteryOk;

  @override
  void initState() {
    super.initState();
    if (Platform.isAndroid) {
      GluOneSdk.instance.isIgnoringBatteryOptimizations().then((v) {
        if (mounted) setState(() => _batteryOk = v);
      }).catchError((Object _) {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final tips = ['tip_distance', 'tip_side', 'tip_no_force_quit', 'tip_bluetooth'];
    return Section(
      title: s.t('connection_tips'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (_batteryOk == false) ...[
          Notice(
            text: s.t('battery_notice'),
            tone: NoticeTone.warn,
            icon: Icons.battery_alert_outlined,
            action: s.t('action_fix'),
            onAction: () async {
              await GluOneSdk.instance.requestIgnoreBatteryOptimizations();
              final v = await GluOneSdk.instance.isIgnoringBatteryOptimizations();
              if (mounted) setState(() => _batteryOk = v);
            },
          ),
          const SizedBox(height: 12),
        ],
        for (final t in tips)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(padding: const EdgeInsets.only(top: 8), child: Container(width: 5, height: 5, decoration: BoxDecoration(color: context.c.muted, shape: BoxShape.circle))),
              const SizedBox(width: 12),
              Expanded(child: Text(s.t(t), style: context.text.bodyMedium)),
            ]),
          ),
      ]),
    );
  }
}
