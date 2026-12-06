import 'package:flutter/material.dart';

import 'cgm/controller.dart';
import 'cloud/account.dart';
import 'cloud/cloud_sync.dart';
import 'cloud/purchases.dart';
import 'cloud/push.dart';
import 'core/theme.dart';
import 'data/journal.dart';
import 'data/settings.dart';
import 'l10n/strings.dart';
import 'ui/screens/onboarding_screen.dart';
import 'ui/shell.dart';

/// Gives every screen access to settings, the CGM controller, the journal and the Glu-One account.
class AppScope extends InheritedWidget {
  const AppScope({
    super.key,
    required this.settings,
    required this.cgm,
    required this.journal,
    required this.account,
    required this.cloud,
    required this.purchases,
    required super.child,
  });

  final AppSettings settings;
  final CgmController cgm;
  final JournalStore journal;
  final Account account;
  final CloudSync cloud;
  final Purchases purchases;

  static AppScope of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!;

  /// Rebuilds [builder] whenever settings, the CGM controller, the journal or the account changes.
  static Widget watch(BuildContext context, Widget Function(BuildContext context, AppScope app) builder) {
    final app = of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([app.settings, app.cgm, app.journal, app.account]),
      builder: (context, _) => builder(context, app),
    );
  }

  @override
  bool updateShouldNotify(AppScope oldWidget) => false;
}

class GluOneApp extends StatelessWidget {
  const GluOneApp({super.key, required this.settings, required this.cgm, required this.journal, required this.account, required this.cloud, required this.purchases});

  final AppSettings settings;
  final CgmController cgm;
  final JournalStore journal;
  final Account account;
  final CloudSync cloud;
  final Purchases purchases;

  @override
  Widget build(BuildContext context) {
    return AppScope(
      settings: settings,
      cgm: cgm,
      journal: journal,
      account: account,
      cloud: cloud,
      purchases: purchases,
      child: ListenableBuilder(
        listenable: settings,
        builder: (context, _) {
          final lang = settings.language;
          return MaterialApp(
            title: 'Glu-One',
            debugShowCheckedModeBanner: false,
            scaffoldMessengerKey: PushRegistration.messengerKey,
            locale: Locale(lang),
            supportedLocales: const [Locale('en'), Locale('ar'), Locale('ckb')],
            localizationsDelegates: localizationDelegates,
            theme: buildTheme(Brightness.light, lang),
            darkTheme: buildTheme(Brightness.dark, lang),
            themeMode: settings.themeMode,
            // Belt and braces for Kurdish: force RTL even if a delegate resolves LTR.
            builder: (context, child) => Directionality(
              textDirection: lang == 'en' ? TextDirection.ltr : TextDirection.rtl,
              child: child ?? const SizedBox.shrink(),
            ),
            home: const _RootGate(),
          );
        },
      ),
    );
  }
}

class _RootGate extends StatelessWidget {
  const _RootGate();

  @override
  Widget build(BuildContext context) {
    final settings = AppScope.of(context).settings;
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) => settings.onboarded ? const Shell() : const OnboardingScreen(),
    );
  }
}
