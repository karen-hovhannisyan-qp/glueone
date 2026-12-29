import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gluone/app.dart';
import 'package:gluone/cgm/controller.dart';
import 'package:gluone/cloud/account.dart';
import 'package:gluone/cloud/cloud_sync.dart';
import 'package:gluone/cloud/purchases.dart';
import 'package:gluone/data/journal.dart';
import 'package:gluone/data/settings.dart';
import 'package:gluone/l10n/strings.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Starts the real app as on a first launch: nothing saved, signed out, no sensor.
Future<AppSettings> pumpFirstLaunch(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  final settings = await AppSettings.load();
  final cgm = CgmController(settings);
  final journal = JournalStore();
  final account = Account(settings);
  // On Android and iOS creating Purchases connects to the store, which doesn't exist in a test.
  debugDefaultTargetPlatformOverride = TargetPlatform.linux;
  final purchases = Purchases(account);
  debugDefaultTargetPlatformOverride = null;
  await tester.pumpWidget(GluOneApp(
    settings: settings,
    cgm: cgm,
    journal: journal,
    account: account,
    cloud: CloudSync(account: account, cgm: cgm, journal: journal, settings: settings),
    purchases: purchases,
  ));
  await tester.pumpAndSettle();
  return settings;
}

void main() {
  testWidgets('first launch offers the three languages', (tester) async {
    await pumpFirstLaunch(tester);
    expect(find.text('Glu-One'), findsOneWidget);
    for (final name in S.languageNames.values) {
      expect(find.text(name), findsOneWidget);
    }
  });

  for (final lang in supportedLanguages) {
    testWidgets('choosing $lang continues onboarding in that language and direction', (tester) async {
      final settings = await pumpFirstLaunch(tester);
      await tester.tap(find.text(S.languageNames[lang]!));
      await tester.pumpAndSettle();

      expect(settings.language, lang);
      final title = find.text(S(lang).t('onb_what_title'));
      expect(title, findsOneWidget);
      expect(Directionality.of(tester.element(title)), lang == 'en' ? TextDirection.ltr : TextDirection.rtl);
    });
  }
}
