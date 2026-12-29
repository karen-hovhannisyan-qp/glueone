import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gluone/app.dart';
import 'package:gluone/cgm/controller.dart';
import 'package:gluone/cgm/demo_source.dart';
import 'package:gluone/cloud/account.dart';
import 'package:gluone/cloud/cloud_sync.dart';
import 'package:gluone/cloud/purchases.dart';
import 'package:gluone/core/theme.dart';
import 'package:gluone/data/journal.dart';
import 'package:gluone/data/settings.dart';
import 'package:gluone/l10n/strings.dart';
import 'package:gluone/ui/screens/account/account_screen.dart';
import 'package:gluone/ui/screens/account/consent_screen.dart';
import 'package:gluone/ui/screens/followed_screen.dart';
import 'package:gluone/ui/screens/sharing_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _withdrawnAt = '2026-12-20T10:00:00.000Z';

/// A signed-in account whose consent requests are answered here instead of by a server.
class _FakeAccount extends Account {
  _FakeAccount(super.settings, {this.withdrawnAt});
  String? withdrawnAt;
  Object? failure;
  final calls = <String>[];

  @override
  Map<String, dynamic>? get user => {'id': 'u', 'email': 'a@example.com', 'name': 'A', 'healthConsentWithdrawnAt': withdrawnAt};

  Future<void> _call(String name, void Function() change) async {
    calls.add(name);
    if (failure != null) throw failure!;
    change();
    notifyListeners();
  }

  @override
  Future<void> withdrawHealthConsent() => _call('withdraw', () => withdrawnAt = _withdrawnAt);
  @override
  Future<void> giveHealthConsent() => _call('give', () => withdrawnAt = null);
  @override
  Future<void> deleteHealthData(String password) => _call('delete $password', () {});
}

void main() {
  group('screens', () {
    /// Taps a button that may be below the visible part of the screen.
    Future<void> tapButton(WidgetTester tester, String text) async {
      await tester.ensureVisible(find.text(text).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text(text).last);
      await tester.pumpAndSettle();
    }

    Future<_FakeAccount> pump(WidgetTester tester, String lang, Widget home, {String? withdrawnAt}) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.625;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({'language': lang});
      FlutterSecureStorage.setMockInitialValues({'gluone.session': 'tok'});
      final settings = await AppSettings.load();
      final cgm = CgmController(settings);
      final journal = JournalStore();
      final account = _FakeAccount(settings, withdrawnAt: withdrawnAt);
      await account.load();
      // On Android and iOS creating Purchases connects to the store, which doesn't exist in a test.
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      final purchases = Purchases(account);
      debugDefaultTargetPlatformOverride = null;
      await tester.pumpWidget(AppScope(
        settings: settings,
        cgm: cgm,
        journal: journal,
        account: account,
        cloud: CloudSync(account: account, cgm: cgm, journal: journal, settings: settings),
        purchases: purchases,
        child: MaterialApp(
          locale: Locale(lang),
          supportedLocales: const [Locale('en'), Locale('ar'), Locale('ckb')],
          localizationsDelegates: localizationDelegates,
          theme: buildTheme(Brightness.light, lang),
          home: home,
        ),
      ));
      await tester.pumpAndSettle();
      return account;
    }

    for (final lang in supportedLanguages) {
      testWidgets('withdraw from the account screen, then give consent again in $lang', (tester) async {
        final s = S(lang);
        final account = await pump(tester, lang, const AccountScreen());
        expect(find.text(s.t('consent_status_on')), findsOneWidget);
        await tester.tap(find.text(s.t('consent_title')));
        await tester.pumpAndSettle();
        for (final key in ['consent_on_body', 'consent_if_store', 'consent_if_share', 'consent_if_phone', 'consent_if_old', 'consent_warning']) {
          expect(find.text(s.t(key)), findsOneWidget, reason: key);
        }

        // Changing one's mind sends nothing.
        await tapButton(tester, s.t('consent_withdraw'));
        await tester.tap(find.text(s.t('cancel')));
        await tester.pumpAndSettle();
        expect(account.calls, isEmpty);

        await tapButton(tester, s.t('consent_withdraw'));
        expect(find.textContaining(s.t('consent_warning')), findsNWidgets(2), reason: 'the dialog repeats the safety warning');
        await tapButton(tester, s.t('consent_withdraw'));
        expect(account.calls, ['withdraw']);
        expect(find.text(s.t('acc_consent_health')), findsOneWidget);
        expect(find.text(s.t('consent_give_note')), findsOneWidget);
        expect(find.textContaining('2026'), findsOneWidget);

        await tapButton(tester, s.t('consent_give'));
        expect(account.calls, ['withdraw', 'give']);
        expect(find.text(s.t('consent_withdraw')), findsOneWidget);
      });
    }

    testWidgets('a failed withdrawal says so and changes nothing', (tester) async {
      final s = S('en');
      final account = await pump(tester, 'en', const ConsentScreen());
      account.failure = Exception('offline');
      await tapButton(tester, s.t('consent_withdraw'));
      await tapButton(tester, s.t('consent_withdraw'));
      expect(find.text(s.t('cloud_err_generic')), findsOneWidget);
      expect(find.text(s.t('consent_withdrawn_done')), findsNothing);
      expect(find.text(s.t('consent_on_body')), findsOneWidget);
    });

    testWidgets('deleting the data is a separate step with the password', (tester) async {
      final s = S('en');
      final account = await pump(tester, 'en', const ConsentScreen(), withdrawnAt: _withdrawnAt);
      await tapButton(tester, s.t('consent_delete'));
      expect(find.text(s.t('consent_delete_body')), findsOneWidget);
      expect(account.calls, isEmpty);
      account.failure = Exception('wrong');
      await tester.enterText(find.byType(TextField), 'nope');
      await tester.tap(find.text(s.t('acc_delete_confirm')));
      await tester.pumpAndSettle();
      expect(find.text(s.t('cloud_err_generic')), findsOneWidget);
      account.failure = null;
      await tester.enterText(find.byType(TextField), 'secret');
      await tester.tap(find.text(s.t('acc_delete_confirm')));
      await tester.pumpAndSettle();
      expect(account.calls, ['delete nope', 'delete secret']);
      expect(find.text(s.t('consent_deleted')), findsOneWidget);
      expect(find.text(s.t('consent_give')), findsOneWidget, reason: 'consent stays withdrawn');
    });

    testWidgets('sharing shows the pause; a follower sees no data', (tester) async {
      final s = S('en');
      await pump(tester, 'en', const SharingScreen(), withdrawnAt: _withdrawnAt);
      expect(find.text(s.t('share_paused')), findsOneWidget);
      final person = {'shareId': 's', 'ownerId': 'o', 'name': 'Zainab', 'alerts': true, 'paused': true, 'latest': null};
      await pump(tester, 'en', Scaffold(body: FollowingTile(person: person, onChanged: () async {})));
      expect(find.text(s.t('follow_paused')), findsOneWidget);
      await pump(tester, 'en', FollowedScreen(person: person));
      expect(find.text(s.t('follow_paused_body')), findsOneWidget);
      expect(find.text(s.t('follow_no_data')), findsNothing);
      await tester.pumpWidget(const SizedBox()); // stops the refresh timer
    });
  });

  group('sync', () {
    late HttpServer server;
    late Account account;
    late CloudSync cloud;
    late CgmController cgm;
    late JournalStore journal;
    HttpOverrides? stub;
    // The server's side.
    String? withdrawnAt;
    final requests = <(String, Map<String, dynamic>)>[];
    /// Whether the native uploader is paused, after every call that said so; and the token it has.
    final paused = <bool?>[];
    String? nativeToken;
    Completer<void>? holdProfile;
    var profileStatus = 200, patchStatus = 200;

    Future<void> answer(HttpRequest req) async {
      final text = await utf8.decodeStream(req);
      final body = text.isEmpty ? <String, dynamic>{} : jsonDecode(text) as Map<String, dynamic>;
      final path = '${req.method} ${req.uri.path.substring(3)}';
      requests.add((path, body));
      Object reply = {};
      final health = path == 'POST /sync/journal' || (path == 'PATCH /me' && (body.containsKey('diabetesType') || body.containsKey('alertSettings')));
      if (path == 'POST /me/consent/withdraw') withdrawnAt = _withdrawnAt;
      if (path == 'POST /me/consent') withdrawnAt = null;
      if (path == 'POST /auth/login') reply = {'token': 'tok${requests.length}', 'user': {'id': 'u2', 'email': 'b@example.com'}};
      if (health && withdrawnAt != null) {
        req.response.statusCode = 403;
        reply = {'error': 'consent_withdrawn'};
      } else if (path.contains(' /me')) {
        reply = {'user': {'id': 'u', 'email': 'a@example.com', 'healthConsentWithdrawnAt': withdrawnAt}};
      }
      if (path == 'PATCH /me' && patchStatus != 200) req.response.statusCode = patchStatus;
      if (path == 'GET /me') {
        req.response.statusCode = profileStatus;
        await holdProfile?.future; // answered late, with what was true when it was asked
      }
      req.response.write(jsonEncode(reply));
      await req.response.close();
    }

    List<Map<String, dynamic>> sent(String path) => [for (final (p, b) in requests) if (p == path) b];
    Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 300));

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      stub = HttpOverrides.current;
      HttpOverrides.global = null; // widget tests answer every request with 400
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen(answer);
      withdrawnAt = null;
      requests.clear();
      paused.clear();
      nativeToken = null;
      holdProfile = null;
      profileStatus = patchStatus = 200;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('gluone/sdk'), (call) async {
        if (call.method == 'configureCloud') nativeToken = (call.arguments as Map)['token'] as String?;
        if (const ['configureCloud', 'pauseCloud'].contains(call.method)) paused.add((call.arguments as Map)['paused'] as bool?);
        return null;
      });
      SharedPreferences.setMockInitialValues({'serverUrl': 'http://127.0.0.1:${server.port}'});
      FlutterSecureStorage.setMockInitialValues({'gluone.session': 'tok'});
      final settings = await AppSettings.load();
      journal = JournalStore();
      account = Account(settings);
      await account.load();
      cloud = CloudSync(account: account, cgm: cgm = CgmController(settings), journal: journal, settings: settings);
      await cloud.start();
      await settle();
    });
    tearDown(() async {
      HttpOverrides.global = stub;
      await server.close(force: true);
    });

    Future<void> addMeal() => journal.applyRemote([
          JournalEntry(id: '0f8fad5b-d9cb-469f-a165-70867728950e', kind: EntryKind.meal, time: DateTime.now(), title: 'Dolma', updatedAt: DateTime.now()),
        ], {});

    test('stops the native uploads and all health data, and resumes after consent', () async {
      expect((nativeToken, paused.last), ('tok', false));
      expect(sent('PATCH /me').single.keys, containsAll(['diabetesType', 'alertSettings']));

      await account.withdrawHealthConsent();
      await settle();
      expect(account.healthConsentWithdrawn, isTrue);
      expect((nativeToken, paused.last), ('tok', true), reason: 'paused, not signed out: it notices consent given on another phone');

      requests.clear();
      await addMeal();
      await cloud.syncJournal();
      await cloud.pushAlertSettings();
      expect(sent('POST /sync/journal'), isEmpty);
      expect(sent('PATCH /me'), [{'language': 'en'}]);

      await account.giveHealthConsent();
      await settle();
      expect(sent('POST /me/consent'), [{'version': consentVersion, 'healthData': true}]);
      expect(paused.last, isFalse);
      expect(((sent('POST /sync/journal').single)['entries'] as List).single, containsPair('title', 'Dolma'));
      expect(sent('PATCH /me').last.keys, contains('alertSettings'), reason: 'sent again although unchanged: they may have been deleted');
    });

    test('a withdrawal on another phone is noticed here too', () async {
      withdrawnAt = _withdrawnAt;
      await cloud.onResumed();
      expect(account.healthConsentWithdrawn, isTrue);
      expect(paused.last, isTrue);
      withdrawnAt = null;
      await cloud.onResumed();
      expect(account.healthConsentWithdrawn, isFalse);
      expect(paused.last, isFalse);

      // Withdrawn and given again elsewhere while this phone was asleep: its uploader had paused by itself.
      paused.clear();
      await cloud.onResumed();
      expect(paused, [false]);
    });

    test('a refused upload refreshes the account', () async {
      withdrawnAt = _withdrawnAt;
      await addMeal();
      account.settings.setLanguage('ar'); // any setting: pushed with the thresholds 3 seconds later
      await Future<void>.delayed(const Duration(milliseconds: 3500));
      expect(account.healthConsentWithdrawn, isTrue);
      expect(paused.last, isTrue);
    });

    test('a slow profile answer does not undo what the person just chose', () async {
      for (final withdraw in [true, false]) {
        holdProfile = Completer<void>();
        final refresh = cloud.onResumed();
        await settle();
        await (withdraw ? account.withdrawHealthConsent() : account.giveHealthConsent());
        holdProfile!.complete();
        await refresh;
        await settle();
        expect(account.healthConsentWithdrawn, withdraw);
        expect(paused.last, withdraw);
      }
    });

    test('without an answer from the server a pause is never ended', () async {
      // The uploader was refused while the app was closed; the saved profile doesn't know about the withdrawal.
      withdrawnAt = _withdrawnAt;
      profileStatus = 503;
      paused.clear();
      await cloud.start();
      await cloud.onResumed();
      expect(paused, [null]);
      profileStatus = 200;
      await cloud.onResumed();
      await settle();
      expect(paused.last, isTrue);
    });

    test('thresholds that did not get through after new consent are sent when the app is opened again', () async {
      await account.withdrawHealthConsent();
      await settle();
      patchStatus = 503;
      await account.giveHealthConsent();
      await settle();
      patchStatus = 200;
      requests.clear();
      await cloud.onResumed();
      expect(sent('PATCH /me').single.keys, contains('alertSettings'));
      requests.clear();
      await cloud.onResumed();
      expect(sent('PATCH /me'), isEmpty, reason: 'only once');
    });

    test('an answer for a session that has ended is dropped', () async {
      for (final status in [200, 401]) {
        holdProfile = Completer<void>();
        profileStatus = status;
        final refresh = account.refresh();
        await settle();
        await account.signOut();
        final late = holdProfile!;
        holdProfile = null;
        profileStatus = 200;
        if (status == 401) await account.signIn(email: 'b@example.com', password: 'x');
        late.complete();
        await refresh;
        expect(account.signedIn, status == 401, reason: 'the new session stays, the old one stays closed');
        expect(account.user == null, status == 200);
        if (status == 200) await account.signIn(email: 'b@example.com', password: 'x');
      }
    });

    test('works in demo mode too, where a real sensor may still be running', () async {
      final demo = DemoCgmSource();
      await cgm.start(demo);
      expect(cgm.isDemo, isTrue);
      paused.clear();
      await account.withdrawHealthConsent();
      await settle();
      expect(paused, [true]);
      await account.giveHealthConsent();
      await settle();
      expect(paused, [true, false]);
      demo.dispose();
    });
  });
}
