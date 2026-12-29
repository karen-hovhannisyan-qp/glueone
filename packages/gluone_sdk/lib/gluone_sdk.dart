/// Glu-One SDK: the public Dart API of the Glu-One CGM engine.
///
/// Apps use only this file. Sensor-vendor code (today: the Yuwell AT5 protocol and algorithm) lives in the native
/// vendor layer and never appears in this API. See README.md in this package.
///
/// The engine lives natively (Android foreground service / iOS background BLE) and keeps running when the Flutter
/// UI is closed. This class is only a remote control + event stream.
library gluone_sdk;

import 'dart:async';

import 'package:flutter/services.dart';

enum CgmLinkState {
  noSensor,
  bluetoothOff,
  permissionMissing,
  searching,
  connecting,
  handshake,
  syncing,
  connected,
  disconnected;

  static CgmLinkState parse(String? s) {
    switch (s) {
      case 'BLUETOOTH_OFF':
        return CgmLinkState.bluetoothOff;
      case 'PERMISSION_MISSING':
        return CgmLinkState.permissionMissing;
      case 'SEARCHING':
        return CgmLinkState.searching;
      case 'CONNECTING':
        return CgmLinkState.connecting;
      case 'HANDSHAKE':
        return CgmLinkState.handshake;
      case 'SYNCING':
        return CgmLinkState.syncing;
      case 'CONNECTED':
        return CgmLinkState.connected;
      case 'DISCONNECTED':
        return CgmLinkState.disconnected;
      default:
        return CgmLinkState.noSensor;
    }
  }
}

Map<String, dynamic> _map(Object? o) => o == null ? <String, dynamic>{} : Map<String, dynamic>.from(o as Map);
int _int(Object? o, [int fallback = 0]) => o is num ? o.toInt() : fallback;
int? _intOrNull(Object? o) => o is num ? o.toInt() : null;

/// One CGM point. [mgdl] is null during warm-up, on sensor errors and for bridged gaps.
class CgmReading {
  const CgmReading({
    required this.sensorId,
    required this.glucoseId,
    required this.timeMs,
    required this.mgdl,
    required this.trend,
    required this.errorCode,
  });

  factory CgmReading.fromMap(Map<String, dynamic> m) => CgmReading(
        sensorId: _int(m['sensorId']),
        glucoseId: _int(m['glucoseId']),
        timeMs: _int(m['timeMs']),
        mgdl: _intOrNull(m['mgdl']),
        trend: _int(m['trend'], 10),
        errorCode: _int(m['errorCode'], -1),
      );

  final int sensorId;
  final int glucoseId;
  final int timeMs;
  final int? mgdl;

  /// SDK trend id: 2 rise fast, 1 rise, 0 steady, -1 fall, -2 fall fast, -3 fall fast & low, 10 none.
  final int trend;

  /// SDK error id (0 = none, -1 = no result).
  final int errorCode;

  DateTime get time => DateTime.fromMillisecondsSinceEpoch(timeMs);
}

class CgmSensor {
  const CgmSensor({
    required this.id,
    required this.name,
    required this.bindTimeMs,
    required this.warmupEndMs,
    required this.expiresMs,
    required this.ssn,
    this.endTimeMs,
    this.endReason,
    this.ssnVerifiedAtMs,
  });

  factory CgmSensor.fromMap(Map<String, dynamic> m) => CgmSensor(
        id: _int(m['id']),
        name: (m['name'] as String?) ?? '',
        bindTimeMs: _int(m['bindTimeMs']),
        warmupEndMs: _int(m['warmupEndMs']),
        expiresMs: _int(m['expiresMs']),
        ssn: (m['ssn'] as String?) ?? '',
        endTimeMs: _intOrNull(m['endTimeMs']),
        endReason: m['endReason'] as String?,
        ssnVerifiedAtMs: _intOrNull(m['ssnVerifiedAtMs']),
      );

  final int id;

  /// Advertised name, e.g. "Anytime5221041971". The digits are the serial printed on the box.
  final String name;
  final int bindTimeMs;
  final int warmupEndMs;
  final int expiresMs;
  final String ssn;
  final int? endTimeMs;
  final String? endReason;
  final int? ssnVerifiedAtMs;

  bool get isActive => endTimeMs == null;
  String get serial => name.replaceFirst(RegExp(r'^Anytime'), '');
  DateTime get bindTime => DateTime.fromMillisecondsSinceEpoch(bindTimeMs);
  DateTime get warmupEnd => DateTime.fromMillisecondsSinceEpoch(warmupEndMs);
  DateTime get expires => DateTime.fromMillisecondsSinceEpoch(expiresMs);
}

class CgmSnapshot {
  const CgmSnapshot({
    required this.state,
    this.detail,
    this.sensor,
    this.lastReading,
    this.pairing = false,
    this.algorithmVersion,
    this.sdkAvailable = true,
  });

  factory CgmSnapshot.fromMap(Map<String, dynamic> m) => CgmSnapshot(
        state: CgmLinkState.parse(m['state'] as String?),
        detail: m['detail'] as String?,
        sensor: m['sensor'] == null ? null : CgmSensor.fromMap(_map(m['sensor'])),
        lastReading: m['lastReading'] == null ? null : CgmReading.fromMap(_map(m['lastReading'])),
        pairing: m['pairing'] == true,
        algorithmVersion: m['algorithmVersion'] as String?,
        sdkAvailable: m['sdkAvailable'] != false,
      );

  final CgmLinkState state;
  final String? detail;
  final CgmSensor? sensor;
  final CgmReading? lastReading;
  final bool pairing;
  final String? algorithmVersion;

  /// false on the iOS simulator (the Yuwell library has no simulator slice).
  final bool sdkAvailable;
}

sealed class CgmEvent {
  const CgmEvent();

  static CgmEvent? fromMap(Map<String, dynamic> m) {
    switch (m['type']) {
      case 'state':
        return CgmStateEvent(CgmLinkState.parse(m['state'] as String?), m['detail'] as String?);
      case 'reading':
        return CgmReadingEvent(CgmReading.fromMap(_map(m['reading'])), live: m['live'] == true);
      case 'backfill':
        return CgmBackfillEvent(_int(m['fromId']), _int(m['toId']));
      case 'pairing':
        return CgmPairingStepEvent((m['step'] as String?) ?? '');
      case 'pairingFailed':
        return CgmPairingFailedEvent((m['code'] as String?) ?? 'unknown');
      case 'bound':
        return CgmBoundEvent(CgmSensor.fromMap(_map(m['sensor'])), restored: m['restored'] == true);
      case 'ssnVerification':
        return CgmSsnVerificationEvent(_int(m['sensorId']), (m['ssn'] as String?) ?? '', (m['name'] as String?) ?? '');
      case 'sensorEnded':
        return CgmSensorEndedEvent(_int(m['sensorId']), (m['reason'] as String?) ?? '');
      case 'sensorWarning':
        return CgmSensorWarningEvent(_int(m['errorCode']));
    }
    return null;
  }
}

class CgmStateEvent extends CgmEvent {
  const CgmStateEvent(this.state, this.detail);
  final CgmLinkState state;
  final String? detail;
}

class CgmReadingEvent extends CgmEvent {
  const CgmReadingEvent(this.reading, {required this.live});
  final CgmReading reading;

  /// false for back-filled history points.
  final bool live;
}

class CgmBackfillEvent extends CgmEvent {
  const CgmBackfillEvent(this.fromId, this.toId);
  final int fromId;
  final int toId;
}

/// Pairing progress: scanning, connecting, set_date, identity, ssn, parameters, init.
class CgmPairingStepEvent extends CgmEvent {
  const CgmPairingStepEvent(this.step);
  final String step;
}

/// Codes: sensor_active, permission, bluetooth_off, not_found, already_bound, connect_failed, timeout,
/// unsupported_device, set_date, identity, ssn, ssn_decode, parameters, init (+ *_timeout variants).
class CgmPairingFailedEvent extends CgmEvent {
  const CgmPairingFailedEvent(this.code);
  final String code;
}

class CgmBoundEvent extends CgmEvent {
  const CgmBoundEvent(this.sensor, {this.restored = false});
  final CgmSensor sensor;

  /// True when the sensor came back from the cloud backup (new phone), not from a new pairing.
  final bool restored;
}

/// Must be verified with the Yuwell server (through your own server) within 15 minutes of binding.
class CgmSsnVerificationEvent extends CgmEvent {
  const CgmSsnVerificationEvent(this.sensorId, this.ssn, this.name);
  final int sensorId;
  final String ssn;
  final String name;
}

/// Reasons: expired, transmitter_reset, user, user_forced.
class CgmSensorEndedEvent extends CgmEvent {
  const CgmSensorEndedEvent(this.sensorId, this.reason);
  final int sensorId;
  final String reason;
}

class CgmSensorWarningEvent extends CgmEvent {
  const CgmSensorWarningEvent(this.errorCode);
  final int errorCode;
}

class CgmPermissionStatus {
  const CgmPermissionStatus({required this.bluetooth, required this.notifications});
  factory CgmPermissionStatus.fromMap(Map<String, dynamic> m) =>
      CgmPermissionStatus(bluetooth: m['bluetooth'] == true, notifications: m['notifications'] == true);
  final bool bluetooth;
  final bool notifications;
}

class GluOneSdk {
  GluOneSdk._();
  static final GluOneSdk instance = GluOneSdk._();

  /// Version of the Glu-One SDK (this package), not of the sensor vendor's library.
  static const String version = '1.0.0';

  static const MethodChannel _methods = MethodChannel('gluone/sdk');
  static const EventChannel _events = EventChannel('gluone/sdk/events');

  Stream<CgmEvent>? _stream;

  Stream<CgmEvent> get events => _stream ??= _events
      .receiveBroadcastStream()
      .map((e) => CgmEvent.fromMap(_map(e)))
      .where((e) => e != null)
      .cast<CgmEvent>()
      .asBroadcastStream();

  Future<CgmSnapshot> initialize() async => CgmSnapshot.fromMap(_map(await _methods.invokeMethod('initialize')));
  Future<CgmSnapshot> getState() async => CgmSnapshot.fromMap(_map(await _methods.invokeMethod('getState')));

  Future<CgmPermissionStatus> permissionStatus() async =>
      CgmPermissionStatus.fromMap(_map(await _methods.invokeMethod('permissionStatus')));
  Future<CgmPermissionStatus> requestPermissions() async =>
      CgmPermissionStatus.fromMap(_map(await _methods.invokeMethod('requestPermissions')));

  Future<bool> isBluetoothOn() async => (await _methods.invokeMethod<bool>('isBluetoothOn')) ?? false;
  Future<bool> requestEnableBluetooth() async => (await _methods.invokeMethod<bool>('requestEnableBluetooth')) ?? false;
  Future<bool> isIgnoringBatteryOptimizations() async =>
      (await _methods.invokeMethod<bool>('isIgnoringBatteryOptimizations')) ?? true;
  Future<bool> requestIgnoreBatteryOptimizations() async =>
      (await _methods.invokeMethod<bool>('requestIgnoreBatteryOptimizations')) ?? false;
  Future<void> openAppSettings() => _methods.invokeMethod('openAppSettings');
  Future<Map<String, dynamic>> deviceInfo() async => _map(await _methods.invokeMethod('deviceInfo'));

  /// [bsn] is the 10-digit pair name extracted from the QR/NFC code (see `Bsn.parse` in the app).
  Future<void> startPairing(String bsn) => _methods.invokeMethod('startPairing', {'bsn': bsn});
  Future<void> cancelPairing() => _methods.invokeMethod('cancelPairing');

  /// Ends the sensor. With [force] the transmitter is not contacted (lost or broken sensor).
  Future<bool> endSensor({bool force = false}) async =>
      (await _methods.invokeMethod<bool>('endSensor', {'force': force})) ?? false;
  Future<void> reconnect() => _methods.invokeMethod('reconnect');

  Future<List<CgmReading>> readings(DateTime from, DateTime to) async {
    final list = await _methods.invokeMethod<List<Object?>>('getReadings', {
      'fromMs': from.millisecondsSinceEpoch,
      'toMs': to.millisecondsSinceEpoch,
    });
    return (list ?? const []).map((e) => CgmReading.fromMap(_map(e))).toList();
  }

  Future<List<CgmSensor>> sensors() async {
    final list = await _methods.invokeMethod<List<Object?>>('getSensors');
    return (list ?? const []).map((e) => CgmSensor.fromMap(_map(e))).toList();
  }

  /// SDK guide §3.4.1.8: replace the SSN and re-derive K/R. Returns false if the new SSN doesn't decode.
  Future<bool> applySsnUpdate(String ssn) async =>
      (await _methods.invokeMethod<bool>('applySsnUpdate', {'ssn': ssn})) ?? false;
  Future<void> markSsnVerified() => _methods.invokeMethod('markSsnVerified');

  /// Alert thresholds + localized notification texts used by the native alert engine.
  Future<void> setAlertConfig({
    required bool enabled,
    required int lowMgdl,
    required int highMgdl,
    required int urgentLowMgdl,
    required int signalLossMinutes,
    required bool mmol,
    required Map<String, String> strings,
  }) =>
      _methods.invokeMethod('setAlertConfig', {
        'enabled': enabled,
        'lowMgdl': lowMgdl,
        'highMgdl': highMgdl,
        'urgentLowMgdl': urgentLowMgdl,
        'signalLossMinutes': signalLossMinutes,
        'unit': mmol ? 'mmol' : 'mgdl',
        'strings': strings,
      });

  Future<String?> exportLogs() => _methods.invokeMethod<String>('exportLogs');

  // ---- Glu-One cloud

  /// Lets the native engine upload readings to the Glu-One server on its own (also in the background).
  /// Pass nulls to stop uploading, e.g. on sign-out.
  /// [paused] starts it paused, see [pauseCloud]; null keeps the current state.
  /// Readings that wait to be uploaded are only ever sent for the [userId] they were waiting for.
  Future<void> configureCloud({String? baseUrl, String? token, String? userId, bool? paused}) =>
      _methods.invokeMethod('configureCloud', {'baseUrl': baseUrl, 'token': token, 'userId': userId, 'paused': paused});

  /// Consent to storing health data was withdrawn (true) or given again (false). While paused no reading is sent, but
  /// the engine keeps asking the server, so uploads resume by themselves when consent is given on another phone.
  Future<void> pauseCloud(bool paused) => _methods.invokeMethod('pauseCloud', {'paused': paused});

  /// The running sensor's pairing keys, for backup to the user's account. Null when no sensor is active.
  Future<Map<String, dynamic>?> exportSensorKeys() async {
    final r = await _methods.invokeMethod<Object?>('exportSensorKeys');
    return r == null ? null : _map(r);
  }

  /// Restores a running sensor from a backup made with [exportSensorKeys]. Returns false when a sensor is
  /// already active, the backup is invalid or the sensor has expired.
  Future<bool> importSensorKeys(Map<String, dynamic> keys) async =>
      (await _methods.invokeMethod<bool>('importSensorKeys', keys)) ?? false;
  Future<String?> cacheDir() => _methods.invokeMethod<String>('cacheDir');
  Future<bool> shareFile(String path, {String mime = 'text/plain', String? title}) async =>
      (await _methods.invokeMethod<bool>('shareFile', {'path': path, 'mime': mime, 'title': title})) ?? false;

  Future<bool> isNfcAvailable() async => (await _methods.invokeMethod<bool>('isNfcAvailable')) ?? false;

  /// Returns the tag text (e.g. "a45221041971"). Throws [PlatformException] with code cancelled / disabled /
  /// unavailable / not_ndef / empty / read_failed.
  Future<String> readNfc({String? prompt}) async => (await _methods.invokeMethod<String>('readNfc', {'prompt': prompt}))!;
  Future<void> cancelNfc() => _methods.invokeMethod('cancelNfc');
}
