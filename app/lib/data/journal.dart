import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

enum EntryKind { meal, activity, note }

enum MealType { breakfast, lunch, dinner, snack }

/// A logged meal, activity or note. Meals are what the glucose response ("meal impact") is computed for.
class JournalEntry {
  JournalEntry({
    required this.id,
    required this.kind,
    required this.time,
    this.title = '',
    this.mealType,
    this.carbs,
    this.minutes,
    this.note = '',
    DateTime? updatedAt,
  }) : updatedAt = updatedAt ?? DateTime.now();

  factory JournalEntry.fromJson(Map<String, dynamic> j) => JournalEntry(
        id: j['id'] as String,
        kind: EntryKind.values.byName(j['kind'] as String),
        time: DateTime.fromMillisecondsSinceEpoch(j['time'] as int),
        title: (j['title'] as String?) ?? '',
        mealType: j['mealType'] == null ? null : MealType.values.byName(j['mealType'] as String),
        carbs: j['carbs'] as int?,
        minutes: j['minutes'] as int?,
        note: (j['note'] as String?) ?? '',
        updatedAt: j['updatedAt'] == null ? null : DateTime.fromMillisecondsSinceEpoch(j['updatedAt'] as int),
      );

  final String id;
  final EntryKind kind;
  final DateTime time;
  final String title;
  final MealType? mealType;

  /// Grams of carbohydrate (optional).
  final int? carbs;

  /// Activity duration in minutes.
  final int? minutes;
  final String note;

  /// When the entry was last changed (for cloud sync: the newer version wins).
  final DateTime updatedAt;

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind.name,
        'time': time.millisecondsSinceEpoch,
        'title': title,
        'mealType': mealType?.name,
        'carbs': carbs,
        'minutes': minutes,
        'note': note,
        'updatedAt': updatedAt.millisecondsSinceEpoch,
      };
}

/// Meals, activities and notes stored as a JSON file in the app's documents directory.
class JournalStore extends ChangeNotifier {
  final List<JournalEntry> _entries = [];
  File? _file;

  /// Deleted entry ids → deletion time, so deletions reach the cloud too.
  final Map<String, int> _deleted = {};

  List<JournalEntry> get all => List.unmodifiable(_entries);

  Future<void> load() async {
    final dir = await getApplicationDocumentsDirectory();
    _file = File('${dir.path}/journal.json');
    if (await _file!.exists()) {
      try {
        final list = jsonDecode(await _file!.readAsString()) as List<dynamic>;
        _entries
          ..clear()
          ..addAll(list.map((e) => JournalEntry.fromJson(Map<String, dynamic>.from(e as Map))));
        _sort();
      } catch (_) {
        // Corrupt file: start fresh rather than crash.
      }
    }
    final tomb = File('${dir.path}/journal_deleted.json');
    if (await tomb.exists()) {
      try {
        _deleted.addAll(Map<String, int>.from(jsonDecode(await tomb.readAsString()) as Map));
      } catch (_) {}
    }
    notifyListeners();
  }

  List<JournalEntry> between(DateTime from, DateTime to, {EntryKind? kind}) => _entries
      .where((e) => !e.time.isBefore(from) && !e.time.isAfter(to) && (kind == null || e.kind == kind))
      .toList();

  Future<void> add(JournalEntry e) async {
    _entries.add(e);
    _sort();
    await _save();
  }

  Future<void> remove(String id) async {
    _entries.removeWhere((e) => e.id == id);
    _deleted[id] = DateTime.now().millisecondsSinceEpoch;
    await _save();
  }

  /// Entries changed and ids deleted after [sinceMs] (cloud upload).
  ({List<JournalEntry> changed, Map<String, int> deleted}) changesSince(int sinceMs) => (
        changed: _entries.where((e) => e.updatedAt.millisecondsSinceEpoch > sinceMs).toList(),
        deleted: Map.fromEntries(_deleted.entries.where((d) => d.value > sinceMs)),
      );

  /// Merges entries from the cloud: the newer version of each entry wins; deleted ones are removed.
  Future<void> applyRemote(List<JournalEntry> remote, Set<String> deletedIds) async {
    for (final r in remote) {
      final i = _entries.indexWhere((e) => e.id == r.id);
      if (i < 0) {
        if (!_deleted.containsKey(r.id)) _entries.add(r);
      } else if (r.updatedAt.isAfter(_entries[i].updatedAt)) {
        _entries[i] = r;
      }
    }
    _entries.removeWhere((e) => deletedIds.contains(e.id));
    _sort();
    await _save();
  }

  Future<void> replaceAll(List<JournalEntry> entries) async {
    _entries
      ..clear()
      ..addAll(entries);
    _sort();
    await _save();
  }

  void _sort() => _entries.sort((a, b) => b.time.compareTo(a.time));

  Future<void> _save() async {
    notifyListeners();
    final f = _file;
    if (f == null) return;
    await f.writeAsString(jsonEncode(_entries.map((e) => e.toJson()).toList()));
    await File('${f.parent.path}/journal_deleted.json').writeAsString(jsonEncode(_deleted));
  }

  static final _rnd = Random.secure();

  /// Random UUID (version 4), the id format the Glu-One server expects.
  static String newId() {
    final b = List<int>.generate(16, (_) => _rnd.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
  }

  static final uuidPattern = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$');
}
