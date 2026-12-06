import 'dart:async';
import 'dart:math' as math;

import 'package:gluone_sdk/gluone_sdk.dart';

import 'source.dart';

/// Simulated AT5 sensor: realistic daily curves (dawn rise, three meals, an occasional night low, walks that
/// blunt dinner spikes). Used for the iOS simulator, sales demos and UI work without hardware.
class DemoCgmSource extends CgmSource {
  DemoCgmSource({DateTime? now}) : _start = (now ?? DateTime.now()).subtract(const Duration(days: 9, hours: 5));

  static const _interval = Duration(minutes: 3);
  static const _serial = '5221041971';

  final DateTime _start;
  final _events = StreamController<CgmEvent>.broadcast();
  Timer? _timer;
  bool _active = true;
  DateTime? _endedAt;

  CgmSensor get _sensor => CgmSensor(
        id: 1,
        name: 'Anytime$_serial',
        bindTimeMs: _start.millisecondsSinceEpoch,
        warmupEndMs: _start.add(const Duration(minutes: 45)).millisecondsSinceEpoch,
        expiresMs: _start.add(const Duration(minutes: 3 * 7695)).millisecondsSinceEpoch,
        ssn: 'DEMO',
        ssnVerifiedAtMs: _start.add(const Duration(minutes: 5)).millisecondsSinceEpoch,
        endTimeMs: _endedAt?.millisecondsSinceEpoch,
      );

  /// Meal times per day (hour, minute, amplitude factor) — also used to seed the demo journal.
  static List<(DateTime, int, double)> mealsFor(DateTime day) {
    final d = DateTime(day.year, day.month, day.day);
    final seed = d.day + d.month * 31;
    double r(int k) => _rnd(seed * 7 + k);
    return [
      (d.add(Duration(hours: 7, minutes: 30 + (r(1) * 50).round())), 0, 0.3 + r(2) * 0.55),
      (d.add(Duration(hours: 13, minutes: 20 + (r(3) * 60).round())), 1, 0.9 + r(4) * 0.6),
      (d.add(Duration(hours: 20, minutes: 30 + (r(5) * 60).round())), 2, 0.7 + r(6) * 0.6),
    ];
  }

  /// True on days the demo user walked after dinner (dinner rise is ~55 % smaller).
  static bool walkedAfterDinner(DateTime day) => _rnd(day.day * 13 + day.month) > 0.5;

  static double _rnd(int seed) {
    final x = math.sin(seed * 12.9898) * 43758.5453;
    return x - x.floorToDouble();
  }

  static int glucoseAt(DateTime t) {
    final h = t.hour + t.minute / 60.0;
    var g = 104.0 + 7 * math.sin(2 * math.pi * (h - 9) / 24);
    g += 20 * math.exp(-math.pow(h - 6.5, 2) / 1.6); // dawn phenomenon
    for (final dayOffset in [0, -1]) {
      final day = t.add(Duration(days: dayOffset));
      for (final (mealTime, type, amp) in mealsFor(day)) {
        final x = t.difference(mealTime).inMinutes.toDouble();
        if (x <= 0 || x > 300) continue;
        var a = 78 * amp;
        if (type == 2 && walkedAfterDinner(day)) a *= 0.45;
        g += a * (x / 48) * math.exp(1 - x / 48); // gamma-shaped response, peak ≈ 48 min
      }
    }
    final d = t.day;
    if (d % 5 == 3 && h > 2 && h < 4.5) g -= 46 * math.sin(math.pi * (h - 2) / 2.5); // occasional night low
    final m = t.millisecondsSinceEpoch / 60000.0;
    g += 4 * math.sin(m / 17) + 3 * math.sin(m / 41 + d) + 2 * math.sin(m / 7.3);
    return g.round().clamp(40, 400).toInt();
  }

  CgmReading _reading(int id) {
    final t = _start.add(_interval * (id + 1));
    final warm = id < 15;
    final dt = t.subtract(const Duration(minutes: 15));
    final slope = (glucoseAt(t) - glucoseAt(dt)) / 15.0;
    final trend = slope > 2 ? 2 : slope > 1 ? 1 : slope < -2 ? -2 : slope < -1 ? -1 : 0;
    return CgmReading(
      sensorId: 1,
      glucoseId: id,
      timeMs: t.millisecondsSinceEpoch,
      mgdl: warm ? null : glucoseAt(t),
      trend: warm ? 10 : trend,
      errorCode: warm ? -1 : 0,
    );
  }

  int get _lastId => DateTime.now().difference(_start).inMinutes ~/ 3 - 1;

  @override
  bool get isDemo => true;

  @override
  Stream<CgmEvent> get events => _events.stream;

  @override
  Future<CgmSnapshot> initialize() async {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => _tick());
    scheduleMicrotask(() => _events.add(CgmStateEvent(_active ? CgmLinkState.connected : CgmLinkState.noSensor, 'demo')));
    return CgmSnapshot(
      state: _active ? CgmLinkState.connected : CgmLinkState.noSensor,
      sensor: _active ? _sensor : null,
      lastReading: _active ? _reading(_lastId) : null,
      algorithmVersion: 'demo',
    );
  }

  int _emitted = -1;

  void _tick() {
    if (!_active) return;
    final last = _lastId;
    if (_emitted < 0) _emitted = last;
    while (_emitted < last) {
      _emitted++;
      _events.add(CgmReadingEvent(_reading(_emitted), live: true));
    }
  }

  @override
  Future<List<CgmReading>> readings(DateTime from, DateTime to) async {
    if (_active == false && _endedAt == null) return [];
    final first = math.max(0, from.difference(_start).inMinutes ~/ 3);
    final endTime = _endedAt ?? DateTime.now();
    final last = math.min(to.difference(_start).inMinutes ~/ 3, endTime.difference(_start).inMinutes ~/ 3 - 1);
    return [for (var i = first; i <= last; i++) _reading(i)];
  }

  @override
  Future<void> startPairing(String bsn) async {
    for (final step in ['scanning', 'connecting', 'set_date', 'identity', 'ssn', 'parameters', 'init']) {
      await Future<void>.delayed(const Duration(milliseconds: 650));
      _events.add(CgmPairingStepEvent(step));
    }
    _active = true;
    _endedAt = null;
    _events.add(CgmBoundEvent(_sensor));
    _events.add(const CgmStateEvent(CgmLinkState.connected, 'demo'));
  }

  @override
  Future<void> cancelPairing() async {}

  @override
  Future<bool> endSensor({bool force = false}) async {
    _active = false;
    _endedAt = DateTime.now();
    _events.add(CgmSensorEndedEvent(1, force ? 'user_forced' : 'user'));
    _events.add(const CgmStateEvent(CgmLinkState.noSensor, null));
    return true;
  }

  @override
  Future<void> reconnect() async => _events.add(const CgmStateEvent(CgmLinkState.connected, 'demo'));
  @override
  Future<bool> applySsnUpdate(String ssn) async => true;
  @override
  Future<void> markSsnVerified() async {}
  @override
  Future<CgmPermissionStatus> permissionStatus() async => const CgmPermissionStatus(bluetooth: true, notifications: true);
  @override
  Future<CgmPermissionStatus> requestPermissions() => permissionStatus();
  @override
  Future<void> setAlertConfig({
    required bool enabled,
    required int lowMgdl,
    required int highMgdl,
    required int urgentLowMgdl,
    required int signalLossMinutes,
    required bool mmol,
    required Map<String, String> strings,
  }) async {}

  @override
  void dispose() {
    _timer?.cancel();
    _events.close();
  }
}
