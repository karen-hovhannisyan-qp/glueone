import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:gluone_sdk/gluone_sdk.dart';

import '../core/stats.dart';
import '../data/settings.dart';
import '../l10n/strings.dart';
import '../services/ssn_service.dart';
import 'source.dart';

enum SsnStatus { idle, notConfigured, checking, verified, updated, failed }

/// Implemented by the cloud layer (lib/cloud/cloud_sync.dart) to react to sensor lifecycle events.
abstract class CgmCloudHooks {
  /// Session token for the Glu-One server, or null when signed out.
  String? get token;
  void onBound(CgmSensor sensor, {required bool restored});
  void onSensorEnded(CgmSensor sensor, String reason);
  void onSsnVerified(CgmSensor sensor);
}

/// App-side state of the CGM: link state, sensor, readings cache (last 31 days) and SSN verification.
class CgmController extends ChangeNotifier {
  CgmController(this.settings);

  final AppSettings settings;
  CgmCloudHooks? cloud;
  CgmSource? _source;
  StreamSubscription<CgmEvent>? _sub;

  CgmLinkState state = CgmLinkState.noSensor;
  String? stateDetail;
  CgmSensor? sensor;
  CgmReading? latest;
  bool sdkAvailable = true;
  String? pairingStep;
  String? pairingError;
  String? lastEndReason;
  int? sensorWarning;
  SsnStatus ssnStatus = SsnStatus.idle;

  /// Sorted by time; keyed by "sensorId:glucoseId" to merge live + back-filled points.
  final List<CgmReading> _readings = [];
  final Map<String, int> _index = {};
  Timer? _notifyDebounce;

  bool get isDemo => _source?.isDemo ?? false;
  CgmSource? get source => _source;
  List<CgmReading> get readings => List.unmodifiable(_readings);

  Future<void> start(CgmSource source) async {
    await _sub?.cancel();
    _source?.dispose();
    _source = source;
    _readings.clear();
    _index.clear();
    _sub = source.events.listen(_onEvent);
    final snap = await source.initialize();
    state = snap.state;
    stateDetail = snap.detail;
    sensor = snap.sensor;
    latest = snap.lastReading;
    sdkAvailable = snap.sdkAvailable;
    await reload();
    await pushAlertConfig();
    final s = sensor;
    if (s != null && s.ssnVerifiedAtMs == null && DateTime.now().difference(s.bindTime).inHours < 24) {
      unawaited(_verifySsn(s.ssn, s.name));
    }
  }

  Future<void> reload() async {
    final src = _source;
    if (src == null) return;
    final now = DateTime.now();
    final list = await src.readings(now.subtract(const Duration(days: 31)), now.add(const Duration(minutes: 5)));
    _readings
      ..clear()
      ..addAll(list)
      ..sort((a, b) => a.timeMs.compareTo(b.timeMs));
    _rebuildIndex();
    CgmReading? newest;
    for (final r in _readings.reversed) {
      if (r.mgdl != null) {
        newest = r;
        break;
      }
    }
    latest = newest ?? latest;
    notifyListeners();
  }

  /// Pushes thresholds and localized notification texts to the native alert engine.
  Future<void> pushAlertConfig() async {
    await _source?.setAlertConfig(
      enabled: settings.alertsEnabled,
      lowMgdl: settings.lowAlert,
      highMgdl: settings.highAlert,
      urgentLowMgdl: settings.urgentLowAlert,
      signalLossMinutes: settings.signalLossMinutes,
      mmol: settings.mmol,
      strings: S(settings.language).nativeStrings(),
    );
  }

  // ------------------------------------------------------------------ queries

  /// Valid glucose points in [from, to].
  List<GPoint> points(DateTime from, DateTime to) {
    final a = from.millisecondsSinceEpoch, b = to.millisecondsSinceEpoch;
    final out = <GPoint>[];
    for (final r in _readings) {
      if (r.timeMs < a) continue;
      if (r.timeMs > b) break;
      final v = r.mgdl;
      if (v != null) out.add(GPoint(r.time, v));
    }
    return out;
  }

  List<GPoint> lastHours(int h) {
    final now = DateTime.now();
    return points(now.subtract(Duration(hours: h)), now.add(const Duration(minutes: 1)));
  }

  int? get minutesSinceLatest => latest == null ? null : DateTime.now().difference(latest!.time).inMinutes;

  bool get isWarmingUp => sensor != null && DateTime.now().isBefore(sensor!.warmupEnd);

  /// Latest value is fresh enough to show as "current" (≤ 15 min).
  bool get hasCurrent => latest?.mgdl != null && (minutesSinceLatest ?? 999) <= 15;

  // ------------------------------------------------------------------ commands

  Future<void> startPairing(String bsn) async {
    pairingError = null;
    pairingStep = 'scanning';
    notifyListeners();
    await _source?.startPairing(bsn);
  }

  Future<void> cancelPairing() async {
    pairingStep = null;
    notifyListeners();
    await _source?.cancelPairing();
  }

  void clearPairing() {
    pairingStep = null;
    pairingError = null;
    notifyListeners();
  }

  Future<void> endSensor({bool force = false}) async => _source?.endSensor(force: force);
  Future<void> reconnect() async => _source?.reconnect();

  // ------------------------------------------------------------------ events

  void _onEvent(CgmEvent e) {
    if (e is CgmStateEvent) {
      state = e.state;
      stateDetail = e.detail;
      _notify();
    } else if (e is CgmReadingEvent) {
      final r = e.reading;
      _upsert(r);
      if (r.mgdl != null && (latest == null || r.timeMs >= latest!.timeMs)) latest = r;
      if (e.live && r.errorCode == 0) sensorWarning = null;
      _notify(debounce: !e.live);
    } else if (e is CgmBackfillEvent) {
      _notify(debounce: true);
    } else if (e is CgmPairingStepEvent) {
      pairingStep = e.step;
      pairingError = null;
      _notify();
    } else if (e is CgmPairingFailedEvent) {
      pairingError = e.code;
      pairingStep = null;
      _notify();
    } else if (e is CgmBoundEvent) {
      sensor = e.sensor;
      if (!e.restored) pairingStep = 'bound';
      if (!isDemo) cloud?.onBound(e.sensor, restored: e.restored);
      lastEndReason = null;
      latest = null;
      _readings.clear();
      _index.clear();
      _notify();
    } else if (e is CgmSsnVerificationEvent) {
      unawaited(_verifySsn(e.ssn, e.name));
    } else if (e is CgmSensorEndedEvent) {
      final ended = sensor;
      if (ended != null && !isDemo) cloud?.onSensorEnded(ended, e.reason);
      sensor = null;
      lastEndReason = e.reason;
      sensorWarning = null;
      _notify();
    } else if (e is CgmSensorWarningEvent) {
      sensorWarning = e.errorCode;
      _notify();
    }
  }

  void _upsert(CgmReading r) {
    final key = '${r.sensorId}:${r.glucoseId}';
    final i = _index[key];
    if (i != null) {
      _readings[i] = r;
      return;
    }
    if (_readings.isEmpty || r.timeMs >= _readings.last.timeMs) {
      _readings.add(r);
      _index[key] = _readings.length - 1;
    } else {
      // Out-of-order (back-fill): insert in place and rebuild the index.
      var lo = 0, hi = _readings.length;
      while (lo < hi) {
        final mid = (lo + hi) >> 1;
        if (_readings[mid].timeMs < r.timeMs) {
          lo = mid + 1;
        } else {
          hi = mid;
        }
      }
      _readings.insert(lo, r);
      _rebuildIndex();
    }
  }

  void _rebuildIndex() {
    _index.clear();
    for (var i = 0; i < _readings.length; i++) {
      _index['${_readings[i].sensorId}:${_readings[i].glucoseId}'] = i;
    }
  }

  void _notify({bool debounce = false}) {
    if (!debounce) {
      _notifyDebounce?.cancel();
      notifyListeners();
      return;
    }
    _notifyDebounce?.cancel();
    _notifyDebounce = Timer(const Duration(milliseconds: 250), notifyListeners);
  }

  // ------------------------------------------------------------------ SSN verification (SDK guide §3.4.1.8)

  /// Must run within 15 minutes of binding. Retries with backoff for ~15 minutes, then again on next launch.
  Future<void> _verifySsn(String ssn, String name) async {
    final url = settings.serverUrl;
    if (isDemo) return;
    final token = cloud?.token;
    if (url.isEmpty || token == null) {
      ssnStatus = SsnStatus.notConfigured;
      notifyListeners();
      return;
    }
    ssnStatus = SsnStatus.checking;
    notifyListeners();
    final svc = SsnService(url, token: token);
    final serial = name.replaceFirst('Anytime', '');
    for (var attempt = 0; attempt < 8; attempt++) {
      try {
        final r = await svc.check(ssn: ssn, sn: name, contact: settings.contact.isEmpty ? null : settings.contact);
        if (r.haveNewCode && (r.newSsn ?? '').isNotEmpty) {
          final ok = await _source!.applySsnUpdate(r.newSsn!);
          await svc.report(oldSsn: ssn, newSsn: r.newSsn, updated: ok, detail: ok ? null : 'new SSN could not be decoded', serial: serial);
          ssnStatus = ok ? SsnStatus.updated : SsnStatus.failed;
        } else {
          // Doc §1: no new SSN → keep the current one and still submit the result.
          // Confirm with Yuwell whether "no update needed" should be reported as updateResult=true (used here).
          await svc.report(oldSsn: ssn, newSsn: ssn, updated: true, detail: 'no new SSN; current SSN kept', serial: serial);
          await _source!.markSsnVerified();
          ssnStatus = SsnStatus.verified;
        }
        final s = sensor;
        if (s != null && ssnStatus != SsnStatus.failed) cloud?.onSsnVerified(s);
        notifyListeners();
        return;
      } catch (_) {
        await Future<void>.delayed(Duration(seconds: 20 * (attempt + 1)));
      }
    }
    ssnStatus = SsnStatus.failed;
    notifyListeners();
  }

  Future<void> retrySsn() async {
    final s = sensor;
    if (s != null) await _verifySsn(s.ssn, s.name);
  }

  @override
  void dispose() {
    _sub?.cancel();
    _notifyDebounce?.cancel();
    _source?.dispose();
    super.dispose();
  }
}
