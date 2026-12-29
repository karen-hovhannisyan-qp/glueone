import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gluone/app.dart';
import 'package:gluone/cgm/controller.dart';
import 'package:gluone/cloud/account.dart';
import 'package:gluone/cloud/api.dart';
import 'package:gluone/cloud/cloud_sync.dart';
import 'package:gluone/cloud/data_export.dart';
import 'package:gluone/cloud/purchases.dart';
import 'package:gluone/core/theme.dart';
import 'package:gluone/data/journal.dart';
import 'package:gluone/data/settings.dart';
import 'package:gluone/l10n/strings.dart';
import 'package:gluone/ui/screens/account/account_screen.dart';
import 'package:gluone/ui/screens/account/export_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('download', () {
    late HttpServer server;
    late Directory temp;
    late GluApi api;
    late FutureOr<void> Function(HttpRequest req) answer;

    HttpOverrides? stub;

    setUp(() async {
      // Widget tests answer every request with 400; these tests talk to a real local server.
      stub = HttpOverrides.current;
      HttpOverrides.global = null;
      temp = await Directory.systemTemp.createTemp('gluone_export_test');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) => answer(req));
      api = GluApi('http://127.0.0.1:${server.port}', token: 'tok');
    });
    tearDown(() async {
      HttpOverrides.global = stub;
      await server.close(force: true);
      await temp.delete(recursive: true);
    });

    List<FileSystemEntity> files() => temp.listSync(recursive: true).whereType<File>().toList();

    test('saves the file with a readable name', () async {
      late Uri uri;
      String? auth;
      answer = (req) async {
        uri = req.uri;
        auth = req.headers.value('authorization');
        for (var i = 0; i < 100; i++) {
          req.response.add(List.filled(10000, i));
        }
        await req.response.close();
      };
      final f = await DataExport.download(api, ExportFormat.csv, temp);
      expect(uri.toString(), '/v1/me/export?format=csv');
      expect(auth, 'Bearer tok');
      expect(f.path, matches(RegExp(r'/glu-one-data-\d{4}-\d\d-\d\d\.zip$')));
      expect(await f.length(), 1000000);
    });

    test('a refused download reports the server code and leaves no file', () async {
      answer = (req) async {
        req.response.statusCode = 429;
        req.response.write('{"error":"export_limited"}');
        await req.response.close();
      };
      await expectLater(DataExport.download(api, ExportFormat.json, temp), throwsA(isA<ApiException>().having((e) => e.code, 'code', 'export_limited')));
      expect(files(), isEmpty);
    });

    test('a broken connection is an error, not a short file', () async {
      answer = (req) async {
        final socket = await req.response.detachSocket(writeHeaders: false);
        socket.write('HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhello\r\n');
        await socket.flush();
        socket.destroy();
      };
      await expectLater(DataExport.download(api, ExportFormat.json, temp), throwsA(isA<ApiException>().having((e) => e.isNetwork, 'isNetwork', true)));
      expect(files(), isEmpty);
    });

    test('clean-up removes our files, nothing else', () async {
      for (final p in ['data_export/a.json', 'other/keep.txt']) {
        await File('${temp.path}/$p').create(recursive: true);
      }
      await DataExport.cleanUp(temp);
      expect(files().map((f) => f.path), ['${temp.path}/other/keep.txt']);
    });
  });

  /// The signed-in app in [lang], showing [home].
  Future<void> pump(WidgetTester tester, String lang, Widget home) async {
    SharedPreferences.setMockInitialValues({'language': lang});
    FlutterSecureStorage.setMockInitialValues({
      'gluone.session': 'tok',
      'gluone.account': jsonEncode({'user': {'id': 'u', 'email': 'a@example.com', 'name': 'A'}}),
    });
    final settings = await AppSettings.load();
    final cgm = CgmController(settings);
    final journal = JournalStore();
    final account = Account(settings);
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
  }

  for (final lang in supportedLanguages) {
    testWidgets('the account screen offers both formats in $lang', (tester) async {
      final s = S(lang);
      await pump(tester, lang, const AccountScreen());
      await tester.tap(find.text(s.t('acc_export')));
      await tester.pumpAndSettle();
      for (final key in ['acc_export_warning', 'acc_export_csv', 'acc_export_json']) {
        expect(find.text(s.t(key)), findsOneWidget, reason: key);
      }
    });
  }

  testWidgets('explains the hourly limit, keeps the file when saving is cancelled, and cleans up', (tester) async {
    final s = S('en');
    final downloaded = <ExportFormat>[], saved = <String>[], discarded = <String>[];
    var download = Completer<File>();
    var saves = false;
    await pump(
      tester,
      'en',
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              builder: (_) => ExportSheet(
                download: (api, format) {
                  downloaded.add(format);
                  return download.future;
                },
                save: (file, format) async {
                  saved.add(file.path);
                  return saves;
                },
                discard: (file) async => discarded.add(file.path),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final csv = find.text(s.t('acc_export_csv'));

    await tester.tap(csv);
    await tester.pump();
    expect(find.text(s.t('acc_export_busy')), findsOneWidget);
    await tester.tap(find.text(s.t('acc_export_json')), warnIfMissed: false);
    expect(downloaded, [ExportFormat.csv], reason: 'one download at a time');
    download.completeError(ApiException(429, 'export_limited'));
    await tester.pumpAndSettle();
    expect(find.text(s.t('cloud_err_export_limited')), findsOneWidget);

    // Closing the save window: the same file is offered again, without another download.
    download = Completer<File>()..complete(File('a.zip'));
    await tester.tap(csv);
    await tester.pumpAndSettle();
    expect(find.byType(ExportSheet), findsOneWidget);
    expect(find.text(s.t('cloud_err_export_limited')), findsNothing);
    saves = true;
    await tester.tap(csv);
    await tester.pumpAndSettle();
    expect(downloaded, [ExportFormat.csv, ExportFormat.csv]);
    expect(saved, ['a.zip', 'a.zip']);
    expect(find.byType(ExportSheet), findsNothing);
    expect(find.text(s.t('acc_export_saved')), findsOneWidget);
    expect(discarded, ['a.zip']);
  });

  testWidgets('the sheet stays open during a download and closes without the screen below it', (tester) async {
    final s = S('en');
    final download = Completer<File>();
    await pump(
      tester,
      'en',
      Builder(builder: (context) => Scaffold(body: TextButton(onPressed: () => ExportSheet.show(context, download: (_, _) => download.future, save: (_, _) async => true, discard: (_) async {}), child: const Text('open')))),
    );
    Future<void> tryToClose() async {
      await tester.tapAt(const Offset(10, 10)); // outside the sheet
      await tester.pump(const Duration(seconds: 1));
      await tester.binding.handlePopRoute(); // Android's back button
      await tester.pump(const Duration(seconds: 1));
      await tester.fling(find.text(s.t('acc_export')), const Offset(0, 400), 2000);
      await tester.pump(const Duration(seconds: 1));
    }

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(s.t('acc_export_csv')));
    await tester.pump();
    await tryToClose();
    expect(find.byType(ExportSheet), findsOneWidget);
    download.complete(File('a.zip'));
    await tester.pumpAndSettle();
    expect(find.byType(ExportSheet), findsNothing);
    expect(find.text('open'), findsOneWidget);
    expect(find.text(s.t('acc_export_saved')), findsOneWidget);

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.byType(ExportSheet), findsNothing, reason: 'it can be closed when nothing is running');
  });

  testWidgets('the sheet can be closed while the save window gives no answer', (tester) async {
    final s = S('en');
    final save = Completer<bool>();
    final discarded = <String>[];
    await pump(
      tester,
      'en',
      Builder(builder: (context) => Scaffold(body: TextButton(onPressed: () => ExportSheet.show(context, download: (_, _) async => File('a.zip'), save: (_, _) => save.future, discard: (file) async => discarded.add(file.path)), child: const Text('open')))),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(s.t('acc_export_csv')));
    await tester.pumpAndSettle();
    expect(find.text(s.t('acc_export_busy')), findsNothing);

    // The copy finishes while the sheet is closing: only the sheet goes, and the file is not deleted under the copy.
    await tester.tapAt(const Offset(10, 10));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(ExportSheet), findsOneWidget);
    expect(discarded, isEmpty);
    save.complete(true);
    await tester.pumpAndSettle();
    expect(find.byType(ExportSheet), findsNothing);
    expect(find.text('open'), findsOneWidget);
    expect(find.text(s.t('acc_export_saved')), findsOneWidget);
    expect(discarded, ['a.zip']);
  });

  testWidgets('the file is deleted only after the copy when the sheet is already gone', (tester) async {
    final save = Completer<bool>();
    final discarded = <String>[];
    final show = ValueNotifier(true);
    final sheet = Scaffold(body: ExportSheet(download: (_, _) async => File('a.zip'), save: (_, _) => save.future, discard: (file) async => discarded.add(file.path)));
    await pump(tester, 'en', ValueListenableBuilder(valueListenable: show, builder: (_, on, _) => on ? sheet : const SizedBox()));
    await tester.tap(find.text(S('en').t('acc_export_csv')));
    await tester.pump();
    show.value = false;
    await tester.pump();
    expect(discarded, isEmpty);
    save.complete(false);
    await tester.pump();
    expect(discarded, ['a.zip']);
  });

  testWidgets('a sheet removed during a download leaves no file behind', (tester) async {
    final download = Completer<File>();
    final discarded = <String>[];
    var saveOpened = false;
    Widget sheet() => Scaffold(
          body: ExportSheet(
            download: (_, _) => download.future,
            save: (_, _) async => saveOpened = true,
            discard: (file) async => discarded.add(file.path),
          ),
        );
    final show = ValueNotifier(true);
    await pump(tester, 'en', ValueListenableBuilder(valueListenable: show, builder: (_, on, _) => on ? sheet() : const SizedBox()));
    await tester.tap(find.text(S('en').t('acc_export_csv')));
    await tester.pump();
    show.value = false;
    await tester.pump();
    download.complete(File('late.zip'));
    await tester.pumpAndSettle();
    expect(discarded, ['late.zip']);
    expect(saveOpened, isFalse);
  });
}
