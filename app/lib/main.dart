import 'dart:async';

import 'package:flutter/material.dart';

import 'app.dart';
import 'cgm/controller.dart';
import 'cgm/demo_source.dart';
import 'cgm/source.dart';
import 'cloud/account.dart';
import 'cloud/cloud_sync.dart';
import 'cloud/data_export.dart';
import 'cloud/purchases.dart';
import 'data/journal.dart';
import 'data/settings.dart';
import 'l10n/strings.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final settings = await AppSettings.load();
  final journal = JournalStore();
  await journal.load();
  final cgm = CgmController(settings);
  final account = Account(settings);
  await account.load();
  final cloud = CloudSync(account: account, cgm: cgm, journal: journal, settings: settings);
  final purchases = Purchases(account)..start();
  runApp(GluOneApp(settings: settings, cgm: cgm, journal: journal, account: account, cloud: cloud, purchases: purchases));
  unawaited(DataExport.cleanUp());
  await startCgm(settings, cgm, journal);
  await cloud.start();
}

/// Connects the app to the real engine, or to the simulator in demo mode / where the SDK isn't available
/// (iOS simulator — libCGMAlgo.a is device-only).
Future<void> startCgm(AppSettings settings, CgmController cgm, JournalStore journal) async {
  CgmSource source = settings.demoMode ? DemoCgmSource() : PluginCgmSource();
  try {
    await cgm.start(source);
  } catch (_) {
    source = DemoCgmSource();
    await settings.setDemoMode(true);
    await cgm.start(source);
  }
  if (!cgm.isDemo && !cgm.sdkAvailable && cgm.sensor == null) {
    await settings.setDemoMode(true);
    source = DemoCgmSource();
    await cgm.start(source);
  }
  if (cgm.isDemo && journal.all.isEmpty) await seedDemoJournal(journal, S(settings.language));
  if (!cgm.isDemo && journal.all.any((e) => e.id.startsWith('demo-'))) {
    // Leaving demo mode: drop the simulated meals so they don't mix with real data.
    await journal.replaceAll(journal.all.where((e) => !e.id.startsWith('demo-')).toList());
  }
}

/// Fills the journal with the meals and walks the demo sensor's curves are built around.
Future<void> seedDemoJournal(JournalStore journal, S s) async {
  final now = DateTime.now();
  final entries = <JournalEntry>[];
  const types = [MealType.breakfast, MealType.lunch, MealType.dinner];
  for (var d = 0; d < 9; d++) {
    final day = now.subtract(Duration(days: d));
    for (final (time, type, _) in DemoCgmSource.mealsFor(day)) {
      if (time.isAfter(now)) continue;
      final variant = (day.day + type) % 3 + 1;
      entries.add(JournalEntry(
        id: 'demo-$d-$type',
        kind: EntryKind.meal,
        time: time,
        title: s.t('demo_meal_${types[type].name}_$variant'),
        mealType: types[type],
        carbs: [45, 70, 60][type] + variant * 5,
      ));
      if (type == 2 && DemoCgmSource.walkedAfterDinner(day)) {
        final walk = time.add(const Duration(minutes: 20));
        if (walk.isBefore(now)) {
          entries.add(JournalEntry(
              id: 'demo-walk-$d', kind: EntryKind.activity, time: walk, title: s.t('demo_walk'), minutes: 25));
        }
      }
    }
  }
  await journal.replaceAll(entries);
}
