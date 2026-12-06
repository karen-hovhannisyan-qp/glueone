import 'dart:io';

import 'package:flutter/material.dart';
import 'package:gluone_sdk/gluone_sdk.dart';

import '../../app.dart';
import '../../l10n/strings.dart';
import '../../main.dart' show startCgm;
import '../widgets/common.dart';
import 'pairing_screen.dart';

/// Language → what the app does → permissions → pair or explore with demo data.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final _pages = PageController();
  int _page = 0;
  bool _requesting = false;
  CgmPermissionStatus? _perms;

  void _next() {
    _pages.nextPage(duration: const Duration(milliseconds: 280), curve: Curves.easeOutCubic);
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  Future<void> _allow() async {
    final app = context.app;
    setState(() => _requesting = true);
    try {
      final p = await (app.cgm.source?.requestPermissions() ?? GluOneSdk.instance.requestPermissions());
      if (Platform.isAndroid && p.bluetooth && !await GluOneSdk.instance.isIgnoringBatteryOptimizations()) {
        await GluOneSdk.instance.requestIgnoreBatteryOptimizations();
      }
      if (!mounted) return;
      setState(() => _perms = p);
      if (p.bluetooth) _next();
    } catch (_) {
      _next();
    } finally {
      if (mounted) setState(() => _requesting = false);
    }
  }

  Future<void> _finish({required bool demo}) async {
    final app = context.app;
    if (demo != app.settings.demoMode) {
      await app.settings.setDemoMode(demo);
      await startCgm(app.settings, app.cgm, app.journal);
      await app.cloud.start();
    }
    await app.settings.setOnboarded(true);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final c = context.c;
    return AppScope.watch(context, (context, app) {
      return Scaffold(
        body: SafeArea(
          child: Column(children: [
            Expanded(
              child: PageView(
                controller: _pages,
                physics: const NeverScrollableScrollPhysics(),
                onPageChanged: (i) => setState(() => _page = i),
                children: [
                  _page0(context),
                  _page1(context),
                  _page2(context),
                  _page3(context),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                for (var i = 0; i < 4; i++)
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    width: i == _page ? 18 : 6,
                    height: 6,
                    decoration: BoxDecoration(color: i == _page ? c.brand : c.line, borderRadius: BorderRadius.circular(3)),
                  ),
              ]),
            ),
          ]),
        ),
      );
    });
  }

  Widget _frame(BuildContext context, {required String title, String? body, required List<Widget> children}) {
    return ListView(padding: const EdgeInsets.fromLTRB(24, 40, 24, 24), children: [
      Text(title, style: context.text.headlineMedium),
      if (body != null) ...[
        const SizedBox(height: 10),
        Text(body, style: context.text.bodyLarge?.copyWith(color: context.c.inkSoft)),
      ],
      const SizedBox(height: 28),
      ...children,
    ]);
  }

  /// Language first, so everything after it is already in the user's language.
  Widget _page0(BuildContext context) {
    final st = context.app.settings;
    final c = context.c;
    return ListView(padding: const EdgeInsets.fromLTRB(24, 56, 24, 24), children: [
      // The brand is always written in Latin letters, in every language.
      Text('Glu-One', style: context.text.displayMedium?.copyWith(color: c.brand, fontFamily: 'Plex'), textDirection: TextDirection.ltr),
      const SizedBox(height: 16),
      Text(context.s.t('onb_tagline'), style: context.text.bodyLarge?.copyWith(color: c.inkSoft)),
      const SizedBox(height: 40),
      for (final lang in supportedLanguages)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Panel(
            radius: 16,
            color: st.language == lang ? c.brandSoft : null,
            onTap: () async {
              await st.setLanguage(lang);
              _next();
            },
            child: Row(children: [
              Expanded(child: Text(S.languageNames[lang]!, style: context.text.titleLarge?.copyWith(fontFamily: lang == 'en' ? 'Plex' : 'PlexArabic'))),
              if (st.language == lang) Icon(Icons.check, color: c.brand),
            ]),
          ),
        ),
    ]);
  }

  Widget _page1(BuildContext context) {
    final s = context.s;
    final points = [
      (Icons.show_chart, s.t('onb_point_live')),
      (Icons.restaurant_outlined, s.t('onb_point_meals')),
      (Icons.notifications_active_outlined, s.t('onb_point_alerts')),
      (Icons.description_outlined, s.t('onb_point_reports')),
    ];
    return _frame(context, title: s.t('onb_what_title'), children: [
      for (final (icon, text) in points)
        Padding(
          padding: const EdgeInsets.only(bottom: 18),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, color: context.c.brand),
            const SizedBox(width: 16),
            Expanded(child: Text(text, style: context.text.bodyLarge)),
          ]),
        ),
      const SizedBox(height: 8),
      Text(s.t('onb_disclaimer'), style: context.text.bodySmall),
      const SizedBox(height: 24),
      FilledButton(onPressed: _next, child: Text(s.t('continue'))),
    ]);
  }

  Widget _page2(BuildContext context) {
    final s = context.s;
    final denied = _perms != null && !_perms!.bluetooth;
    return _frame(context, title: s.t('onb_perm_title'), body: s.t('onb_perm_body'), children: [
      _permRow(context, Icons.bluetooth, s.t('perm_bluetooth'), s.t('perm_bluetooth_body')),
      _permRow(context, Icons.notifications_outlined, s.t('perm_notifications'), s.t('perm_notifications_body')),
      if (Platform.isAndroid) _permRow(context, Icons.battery_charging_full, s.t('perm_battery'), s.t('perm_battery_body')),
      if (denied) ...[
        Notice(text: s.t('perm_denied'), tone: NoticeTone.danger, action: s.t('app_settings'), onAction: GluOneSdk.instance.openAppSettings),
        const SizedBox(height: 16),
      ],
      FilledButton(onPressed: _requesting ? null : _allow, child: Text(s.t('action_allow'))),
      TextButton(onPressed: _next, child: Text(s.t('not_now'))),
    ]);
  }

  Widget _permRow(BuildContext context, IconData icon, String title, String body) => Padding(
        padding: const EdgeInsets.only(bottom: 20),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: context.c.brand),
          const SizedBox(width: 16),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: context.text.titleMedium),
              const SizedBox(height: 2),
              Text(body, style: context.text.bodySmall),
            ]),
          ),
        ]),
      );

  Widget _page3(BuildContext context) {
    final s = context.s;
    return _frame(context, title: s.t('onb_start_title'), body: s.t('onb_start_body'), children: [
      FilledButton.icon(
        onPressed: () async {
          // Pair on top of onboarding, then finish (finishing first would unmount this screen).
          await PairingScreen.open(context);
          if (context.mounted) await _finish(demo: false);
        },
        icon: const Icon(Icons.add),
        label: Text(s.t('pair_sensor')),
      ),
      const SizedBox(height: 10),
      OutlinedButton(onPressed: () => _finish(demo: true), child: Text(s.t('explore_demo'))),
      const SizedBox(height: 10),
      TextButton(onPressed: () => _finish(demo: false), child: Text(s.t('later'))),
    ]);
  }
}
