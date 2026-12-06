import 'dart:io';

import 'package:flutter/material.dart';
import 'package:gluone_sdk/gluone_sdk.dart';

import '../../app.dart';
import '../../core/glucose.dart';
import '../../l10n/strings.dart';
import '../../main.dart' show startCgm;
import '../widgets/common.dart';
import 'account/account_screen.dart';
import 'account/sign_in_screen.dart';
import 'plans_screen.dart';
import 'sharing_screen.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return AppScope.watch(context, (context, app) {
      final s = context.s;
      final st = app.settings;
      final u = st.units;

      Future<void> alertsChanged() => app.cgm.pushAlertConfig();

      return Scaffold(
        appBar: AppBar(title: Text(s.t('settings'))),
        body: ListView(padding: const EdgeInsets.only(bottom: 32), children: [
          _Header(s.t('set_account')),
          if (app.account.signedIn) ...[
            ListTile(
              leading: const Icon(Icons.account_circle_outlined),
              title: Text(app.account.displayName),
              subtitle: Text(app.account.email, textDirection: TextDirection.ltr),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => AccountScreen.open(context),
            ),
            ListTile(
              leading: const Icon(Icons.group_outlined),
              title: Text(s.t('share_title')),
              subtitle: Text(s.t('share_settings_body')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => SharingScreen.open(context),
            ),
            ListTile(
              leading: const Icon(Icons.workspace_premium_outlined),
              title: Text(s.t('plus_title')),
              subtitle: Text(app.account.planName),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => PlansScreen.open(context),
            ),
          ] else
            ListTile(
              leading: const Icon(Icons.account_circle_outlined),
              title: Text(s.t('acc_sign_in_or_create')),
              subtitle: Text(s.t('acc_settings_body')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => SignInScreen.open(context),
            ),
          _Header(s.t('set_profile')),
          ListTile(
            leading: const Icon(Icons.person_outline),
            title: Text(s.t('your_name')),
            subtitle: Text(st.name.isEmpty ? s.t('not_set') : st.name),
            onTap: () async {
              final v = await _prompt(context, s.t('your_name'), st.name);
              if (v != null) await st.setName(v);
            },
          ),
          ListTile(
            leading: const Icon(Icons.medical_information_outlined),
            title: Text(s.t('diabetes_type')),
            subtitle: Text(s.t('dt_${st.diabetesType}')),
            onTap: () async {
              final v = await _choose(context, s.t('diabetes_type'),
                  {for (final k in ['type1', 'type2', 'prediabetes', 'gestational', 'other']) k: s.t('dt_$k')}, st.diabetesType);
              if (v != null) await st.setDiabetesType(v);
            },
          ),
          _Header(s.t('set_display')),
          ListTile(
            leading: const Icon(Icons.translate),
            title: Text(s.t('language')),
            subtitle: Text(S.languageNames[st.language] ?? st.language),
            onTap: () async {
              final v = await _choose(context, s.t('language'), S.languageNames, st.language);
              if (v != null) {
                await st.setLanguage(v);
                await app.cgm.pushAlertConfig(); // notification texts follow the app language
              }
            },
          ),
          SwitchListTile(
            secondary: const Icon(Icons.straighten),
            title: Text(s.t('use_mmol')),
            subtitle: Text(st.mmol ? 'mmol/L' : 'mg/dL'),
            value: st.mmol,
            onChanged: (v) async {
              await st.setMmol(v);
              await alertsChanged();
            },
          ),
          SwitchListTile(
            secondary: const Icon(Icons.schedule),
            title: Text(s.t('use_24h')),
            value: st.use24h,
            onChanged: st.setUse24h,
          ),
          ListTile(
            leading: const Icon(Icons.dark_mode_outlined),
            title: Text(s.t('theme')),
            subtitle: Text(s.t('theme_${st.themeMode.name}')),
            onTap: () async {
              final v = await _choose(context, s.t('theme'), {for (final m in ThemeMode.values) m.name: s.t('theme_${m.name}')}, st.themeMode.name);
              if (v != null) await st.setThemeMode(ThemeMode.values.byName(v));
            },
          ),
          _Header(s.t('set_targets')),
          _StepperTile(
            title: s.t('target_low'),
            mgdl: st.targetLow,
            units: u,
            min: 60,
            max: st.targetHigh - 20,
            onChanged: (v) => st.setTargets(v, st.targetHigh),
          ),
          _StepperTile(
            title: s.t('target_high'),
            mgdl: st.targetHigh,
            units: u,
            min: st.targetLow + 20,
            max: 250,
            onChanged: (v) => st.setTargets(st.targetLow, v),
          ),
          Padding(padding: const EdgeInsets.fromLTRB(20, 4, 20, 8), child: Text(s.t('targets_explainer'), style: context.text.bodySmall)),
          _Header(s.t('set_alerts')),
          SwitchListTile(
            secondary: const Icon(Icons.notifications_active_outlined),
            title: Text(s.t('alerts_on')),
            value: st.alertsEnabled,
            onChanged: (v) async {
              await st.setAlertsEnabled(v);
              await alertsChanged();
            },
          ),
          _StepperTile(
            title: s.t('alert_low'),
            mgdl: st.lowAlert,
            units: u,
            min: 60,
            max: 100,
            onChanged: (v) async {
              await st.setLowAlert(v);
              await alertsChanged();
            },
          ),
          _StepperTile(
            title: s.t('alert_high'),
            mgdl: st.highAlert,
            units: u,
            min: 140,
            max: 350,
            onChanged: (v) async {
              await st.setHighAlert(v);
              await alertsChanged();
            },
          ),
          ListTile(
            leading: const Icon(Icons.priority_high),
            title: Text(s.t('alert_urgent_low')),
            trailing: Text('${u.value(st.urgentLowAlert)} ${u.label}', textDirection: TextDirection.ltr),
            subtitle: Text(s.t('alert_urgent_low_fixed')),
          ),
          ListTile(
            leading: const Icon(Icons.signal_cellular_connected_no_internet_0_bar),
            title: Text(s.t('alert_signal_loss')),
            subtitle: Text(s.t('after_minutes', {'m': st.signalLossMinutes})),
            onTap: () async {
              final v = await _choose(context, s.t('alert_signal_loss'),
                  {for (final m in [15, 20, 30, 45, 60]) '$m': s.t('after_minutes', {'m': m})}, '${st.signalLossMinutes}');
              if (v != null) {
                await st.setSignalLossMinutes(int.parse(v));
                await alertsChanged();
              }
            },
          ),
          if (Platform.isAndroid) ...[
            _Header(s.t('set_reliability')),
            ListTile(
              leading: const Icon(Icons.battery_saver_outlined),
              title: Text(s.t('battery_title')),
              subtitle: Text(s.t('battery_body')),
              onTap: GluOneSdk.instance.requestIgnoreBatteryOptimizations,
            ),
            ListTile(
              leading: const Icon(Icons.app_settings_alt_outlined),
              title: Text(s.t('app_settings')),
              subtitle: Text(s.t('app_settings_body')),
              onTap: GluOneSdk.instance.openAppSettings,
            ),
          ],
          _Header(s.t('set_server')),
          // Store builds set the server at build time (GLUONE_SERVER_URL) and don't let people change it.
          if (const String.fromEnvironment('GLUONE_SERVER_URL').isEmpty)
            ListTile(
              leading: const Icon(Icons.dns_outlined),
              title: Text(s.t('server_url')),
              subtitle: Text(st.serverUrl.isEmpty ? s.t('server_not_set') : st.serverUrl, textDirection: TextDirection.ltr),
              onTap: () async {
                final v = await _prompt(context, s.t('server_url'), st.serverUrl, hint: 'https://api.example.com');
                if (v != null) await st.setServerUrl(v);
              },
            ),
          ListTile(
            leading: const Icon(Icons.alternate_email),
            title: Text(s.t('contact')),
            subtitle: Text(st.contact.isEmpty ? s.t('contact_body') : st.contact, textDirection: st.contact.isEmpty ? null : TextDirection.ltr),
            onTap: () async {
              final v = await _prompt(context, s.t('contact'), st.contact);
              if (v != null) await st.setContact(v);
            },
          ),
          _Header(s.t('set_support')),
          SwitchListTile(
            secondary: const Icon(Icons.science_outlined),
            title: Text(s.t('demo_mode')),
            subtitle: Text(s.t('demo_mode_body')),
            value: st.demoMode,
            onChanged: (v) async {
              await st.setDemoMode(v);
              await startCgm(st, app.cgm, app.journal);
              await app.cloud.start();
            },
          ),
          ListTile(
            leading: const Icon(Icons.bug_report_outlined),
            title: Text(s.t('export_logs')),
            subtitle: Text(s.t('export_logs_body')),
            onTap: () async {
              final messenger = ScaffoldMessenger.of(context);
              final failed = s.t('share_failed');
              final path = await GluOneSdk.instance.exportLogs();
              final ok = path != null && await GluOneSdk.instance.shareFile(path, title: s.t('export_logs'));
              if (!ok) messenger.showSnackBar(SnackBar(content: Text(failed)));
            },
          ),
          ListTile(
            leading: const Icon(Icons.info_outline),
            title: Text(s.t('about')),
            subtitle: Text(s.t('about_body')),
          ),
        ]),
      );
    });
  }

  static Future<String?> _prompt(BuildContext context, String title, String initial, {String? hint}) {
    final ctl = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(controller: ctl, autofocus: true, decoration: InputDecoration(hintText: hint)),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(ctx.s.t('cancel'))),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(ctl.text.trim()), child: Text(ctx.s.t('save'))),
        ],
      ),
    );
  }

  static Future<String?> _choose(BuildContext context, String title, Map<String, String> options, String current) {
    return showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 8), child: Text(title, style: ctx.text.titleLarge)),
          for (final e in options.entries)
            ListTile(
              title: Text(e.value),
              trailing: e.key == current ? Icon(Icons.check, color: ctx.c.brand) : null,
              onTap: () => Navigator.of(ctx).pop(e.key),
            ),
          const SizedBox(height: 8),
        ]),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.text);
  final String text;

  @override
  Widget build(BuildContext context) =>
      Padding(padding: const EdgeInsets.fromLTRB(20, 24, 20, 6), child: Text(text, style: context.text.titleSmall?.copyWith(color: context.c.brand)));
}

/// − value + editor. Values are stored in mg/dL; shown in the user's unit. Steps of 5 mg/dL (≈0.3 mmol/L).
class _StepperTile extends StatelessWidget {
  const _StepperTile({required this.title, required this.mgdl, required this.units, required this.min, required this.max, required this.onChanged});
  final String title;
  final int mgdl;
  final Units units;
  final int min;
  final int max;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      title: Text(title),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        IconButton(icon: const Icon(Icons.remove), onPressed: mgdl - 5 < min ? null : () => onChanged(mgdl - 5)),
        SizedBox(
          width: 92,
          child: Text('${units.value(mgdl)} ${units.label}', textAlign: TextAlign.center, textDirection: TextDirection.ltr, style: context.text.titleSmall),
        ),
        IconButton(icon: const Icon(Icons.add), onPressed: mgdl + 5 > max ? null : () => onChanged(mgdl + 5)),
      ]),
    );
  }
}
