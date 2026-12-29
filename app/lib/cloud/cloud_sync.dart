import 'dart:async';

import 'package:gluone_sdk/gluone_sdk.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../cgm/controller.dart';
import '../data/journal.dart';
import '../data/settings.dart';
import 'account.dart';
import 'api.dart';
import 'push.dart';

/// Connects the local app to the Glu-One server:
/// - lets the native engine upload readings (also in the background) for followers and clinics,
/// - backs up the running sensor's pairing keys and restores them on a new phone,
/// - reports pairing and sensor end for the stock records, and checks activation before pairing,
/// - syncs the meal/activity journal and alert thresholds, and registers the phone for push.
///
/// While consent to storing health data is withdrawn, readings, journal and thresholds stay on the phone.
class CloudSync implements CgmCloudHooks {
  CloudSync({required this.account, required this.cgm, required this.journal, required this.settings}) {
    cgm.cloud = this;
    account.addListener(_onAccountChanged);
    journal.addListener(_onJournalChanged);
    settings.addListener(_onSettingsChanged);
  }

  final Account account;
  final CgmController cgm;
  final JournalStore journal;
  final AppSettings settings;

  bool _wasSignedIn = false;
  bool _wasWithdrawn = false;
  Timer? _journalTimer;
  Timer? _settingsTimer;
  String? _lastAlertSignature;

  bool get _active => account.signedIn && !cgm.isDemo;

  @override
  String? get token => account.token;

  /// Call once at start-up after the account and CGM controller are loaded.
  Future<void> start() async {
    _wasSignedIn = account.signedIn;
    _wasWithdrawn = account.healthConsentWithdrawn;
    if (!_wasSignedIn) return;
    await onSignedIn();
    await _refresh();
  }

  void _onAccountChanged() {
    final withdrawn = account.healthConsentWithdrawn;
    if (account.signedIn && !_wasSignedIn) {
      _wasSignedIn = true;
      _wasWithdrawn = withdrawn;
      unawaited(onSignedIn());
    } else if (!account.signedIn && _wasSignedIn) {
      _wasSignedIn = false;
      unawaited(_onSignedOut());
    } else if (account.signedIn && withdrawn != _wasWithdrawn) {
      _wasWithdrawn = withdrawn;
      unawaited(_onConsentChanged());
    }
  }

  /// Consent withdrawn or given again, here or on another phone.
  Future<void> _onConsentChanged() async {
    // Also in demo mode: a real sensor may still be running in the background.
    await _guard(() => GluOneSdk.instance.pauseCloud(account.healthConsentWithdrawn));
    if (account.healthConsentWithdrawn) return;
    _lastAlertSignature = null; // the server may have deleted the thresholds
    await _guard(syncJournal);
    await _guard(pushAlertSettings);
  }

  /// The app came to the foreground: consent may have changed on another phone, and the native uploader pauses by itself
  /// when the server refuses its readings. Also retries what failed to be sent.
  Future<void> onResumed() async {
    if (!await _refresh()) return;
    await _guard(syncJournal);
    await _guard(pushAlertSettings);
  }

  /// Reads the account from the server and tells the native uploader whether it may send readings.
  Future<bool> _refresh() async {
    if (!await account.refresh()) return false;
    final stored = account.user?['alertSettings'];
    if (stored is Map && stored.isEmpty) _lastAlertSignature = null; // deleted on another phone
    await _guard(() => _configureNative(fresh: true));
    return true;
  }

  Future<void> onSignedIn() async {
    if (cgm.isDemo) return;
    await _guard(_configureNative);
    await _guard(restoreSensor);
    await _guard(() => syncJournal(pull: true));
    await _guard(pushAlertSettings);
    await _guard(() => PushRegistration.register(account));
  }

  Future<void> _onSignedOut() async {
    if (cgm.isDemo || !cgm.sdkAvailable) return;
    await _guard(() => GluOneSdk.instance.configureCloud());
    await _guard(PushRegistration.unregisterLocal);
  }

  /// Only a [fresh] answer from the server may end a pause: the uploader may know about a withdrawal that the profile
  /// saved on this phone doesn't show yet.
  Future<void> _configureNative({bool fresh = false}) async {
    if (cgm.isDemo || !cgm.sdkAvailable) return;
    await GluOneSdk.instance.configureCloud(
      baseUrl: settings.serverUrl,
      token: account.token,
      userId: account.userId,
      paused: account.healthConsentWithdrawn || fresh ? account.healthConsentWithdrawn : null,
    );
  }

  // ------------------------------------------------------------------ sensors

  /// On a new phone (or after reinstalling): brings back the sensor that is still running.
  Future<bool> restoreSensor() async {
    if (!_active || !cgm.sdkAvailable || cgm.sensor != null) return false;
    final r = await account.api.get('/sensors/keys');
    final list = (r['sensors'] as List?) ?? const [];
    if (list.isEmpty) return false;
    final keys = Map<String, dynamic>.from((list.first as Map)['keys'] as Map);
    return GluOneSdk.instance.importSensorKeys(keys);
  }

  /// Checks the sensor against stock before pairing. Throws [ApiException] (e.g. `sensor_already_used`).
  Future<void> activate(String serial) => account.api.post('/sensors/activate', body: {'serial': serial});

  @override
  void onBound(CgmSensor sensor, {required bool restored}) {
    if (!_active || restored) return;
    unawaited(_guard(() async {
      await account.api.post('/sensors/${sensor.serial}/paired', body: {
        'pairedAtMs': sensor.bindTimeMs,
        'expiresAtMs': sensor.expiresMs,
        'ssn': sensor.ssn,
      });
      await backupKeys(sensor);
    }));
  }

  /// After SSN verification the keys may contain a new calibration code: back them up again.
  @override
  void onSsnVerified(CgmSensor sensor) {
    if (_active) unawaited(_guard(() => backupKeys(sensor)));
  }

  @override
  void onSensorEnded(CgmSensor sensor, String reason) {
    if (!_active) return;
    unawaited(_guard(() => account.api.post('/sensors/${sensor.serial}/ended', body: {'reason': reason})));
  }

  Future<void> backupKeys(CgmSensor sensor) async {
    final keys = await GluOneSdk.instance.exportSensorKeys();
    if (keys == null) return;
    await account.api.put('/sensors/${sensor.serial}/keys', body: {'keys': keys});
  }

  // ------------------------------------------------------------------ journal

  void _onJournalChanged() {
    if (!_active) return;
    _journalTimer?.cancel();
    _journalTimer = Timer(const Duration(seconds: 8), () => unawaited(_guard(syncJournal)));
  }

  String get _pushedKey => 'gluone.journal.pushedAt.${account.userId}';
  static const _mealTypes = MealType.values;

  Future<void> syncJournal({bool pull = false}) async {
    if (!_active) return;
    final prefs = await SharedPreferences.getInstance();
    if (pull) {
      final r = await account.api.get('/sync/journal');
      final remote = <JournalEntry>[];
      final deleted = <String>{};
      for (final raw in (r['entries'] as List? ?? const [])) {
        final e = Map<String, dynamic>.from(raw as Map);
        if (e['deleted'] == true) {
          deleted.add(e['id'] as String);
          continue;
        }
        final mt = e['mealType'] as int?;
        remote.add(JournalEntry(
          id: e['id'] as String,
          kind: EntryKind.values.byName(e['kind'] as String),
          time: DateTime.fromMillisecondsSinceEpoch(e['t'] as int),
          title: (e['title'] as String?) ?? '',
          mealType: mt == null || mt < 0 || mt >= _mealTypes.length ? null : _mealTypes[mt],
          carbs: e['carbs'] as int?,
          minutes: e['minutes'] as int?,
          note: (e['note'] as String?) ?? '',
          updatedAt: DateTime.fromMillisecondsSinceEpoch(e['updatedAt'] as int),
        ));
      }
      await journal.applyRemote(remote, deleted);
    }
    if (account.healthConsentWithdrawn) return; // entries wait here until consent is given again

    final since = prefs.getInt(_pushedKey) ?? 0;
    final startedAt = DateTime.now().millisecondsSinceEpoch;
    final changes = journal.changesSince(since);
    final out = <Map<String, dynamic>>[
      for (final e in changes.changed)
        if (JournalStore.uuidPattern.hasMatch(e.id))
          {
            'id': e.id,
            'kind': e.kind.name,
            't': e.time.millisecondsSinceEpoch,
            'title': e.title,
            'mealType': e.mealType?.index,
            'carbs': e.carbs,
            'minutes': e.minutes,
            'note': e.note.isEmpty ? null : e.note,
            'updatedAt': e.updatedAt.millisecondsSinceEpoch,
          },
      for (final d in changes.deleted.entries)
        if (JournalStore.uuidPattern.hasMatch(d.key)) {'id': d.key, 'kind': 'note', 't': d.value, 'deleted': true, 'updatedAt': d.value},
    ];
    for (var i = 0; i < out.length; i += 500) {
      await account.api.post('/sync/journal', body: {'entries': out.sublist(i, i + 500 > out.length ? out.length : i + 500)});
    }
    await prefs.setInt(_pushedKey, startedAt);
  }

  // ------------------------------------------------------------------ alert thresholds (for followers' alerts)

  void _onSettingsChanged() {
    if (!_active) return;
    _settingsTimer?.cancel();
    _settingsTimer = Timer(const Duration(seconds: 3), () => unawaited(_guard(pushAlertSettings)));
  }

  Future<void> pushAlertSettings() async {
    if (!_active) return;
    final body = {
      'language': settings.language,
      if (!account.healthConsentWithdrawn) ...{
        'diabetesType': settings.diabetesType,
        'alertSettings': {
          'lowMgdl': settings.lowAlert.clamp(55, 100),
          'highMgdl': settings.highAlert.clamp(0, 400),
          'urgentLowMgdl': settings.urgentLowAlert.clamp(40, 70),
        },
      },
    };
    final sig = body.toString();
    if (sig == _lastAlertSignature) return;
    await account.api.patch('/me', body: body);
    _lastAlertSignature = sig;
  }

  /// Cloud calls never break the local app: failures are retried on the next change or launch.
  Future<T?> _guard<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } catch (e) {
      // Withdrawn on another phone: the refreshed account stops the uploads here too.
      if (e is ApiException && e.code == 'consent_withdrawn' && !account.healthConsentWithdrawn) await account.refresh();
      return null;
    }
  }
}
