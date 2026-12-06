import 'package:gluone_sdk/gluone_sdk.dart';

/// Where glucose data comes from: the real Yuwell engine, or the demo simulator.
abstract class CgmSource {
  bool get isDemo;
  Stream<CgmEvent> get events;
  Future<CgmSnapshot> initialize();
  Future<List<CgmReading>> readings(DateTime from, DateTime to);
  Future<void> startPairing(String bsn);
  Future<void> cancelPairing();
  Future<bool> endSensor({bool force = false});
  Future<void> reconnect();
  Future<bool> applySsnUpdate(String ssn);
  Future<void> markSsnVerified();
  Future<CgmPermissionStatus> permissionStatus();
  Future<CgmPermissionStatus> requestPermissions();
  Future<void> setAlertConfig({
    required bool enabled,
    required int lowMgdl,
    required int highMgdl,
    required int urgentLowMgdl,
    required int signalLossMinutes,
    required bool mmol,
    required Map<String, String> strings,
  });
  void dispose() {}
}

class PluginCgmSource extends CgmSource {
  final GluOneSdk _cgm = GluOneSdk.instance;

  @override
  bool get isDemo => false;
  @override
  Stream<CgmEvent> get events => _cgm.events;
  @override
  Future<CgmSnapshot> initialize() => _cgm.initialize();
  @override
  Future<List<CgmReading>> readings(DateTime from, DateTime to) => _cgm.readings(from, to);
  @override
  Future<void> startPairing(String bsn) => _cgm.startPairing(bsn);
  @override
  Future<void> cancelPairing() => _cgm.cancelPairing();
  @override
  Future<bool> endSensor({bool force = false}) => _cgm.endSensor(force: force);
  @override
  Future<void> reconnect() => _cgm.reconnect();
  @override
  Future<bool> applySsnUpdate(String ssn) => _cgm.applySsnUpdate(ssn);
  @override
  Future<void> markSsnVerified() => _cgm.markSsnVerified();
  @override
  Future<CgmPermissionStatus> permissionStatus() => _cgm.permissionStatus();
  @override
  Future<CgmPermissionStatus> requestPermissions() => _cgm.requestPermissions();
  @override
  Future<void> setAlertConfig({
    required bool enabled,
    required int lowMgdl,
    required int highMgdl,
    required int urgentLowMgdl,
    required int signalLossMinutes,
    required bool mmol,
    required Map<String, String> strings,
  }) =>
      _cgm.setAlertConfig(
        enabled: enabled,
        lowMgdl: lowMgdl,
        highMgdl: highMgdl,
        urgentLowMgdl: urgentLowMgdl,
        signalLossMinutes: signalLossMinutes,
        mmol: mmol,
        strings: strings,
      );
}
