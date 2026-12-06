# Glu-One SDK

The CGM engine behind the Glu-One app, as a Flutter plugin with native engines for Android (Kotlin) and iOS
(Swift). Apps depend only on `package:gluone_sdk`. Everything that belongs to the sensor vendor (today the Yuwell
AT5 protocol library and glucose algorithm) sits in an internal vendor layer and never appears in the public API.

SDK version: `GluOneSdk.version` (1.0.0).

## Layers

```
Your app (Flutter UI)
  │   package:gluone_sdk: GluOneSdk.instance, the only API apps use
  ▼
Glu-One engine (your code)
  │   Bluetooth link, serial GATT queue, sensor session, reconnect policy, backfill,
  │   storage, alerts, Android foreground service, iOS state restoration
  │   Talks to the sensor only through ports:
  │     Android  core/Ports.kt     CgmProtocol, CgmAlgorithm
  │     iOS      CgmCore.swift     CgmCodec, CgmAlgorithmPort
  ▼
Vendor layer: Yuwell AT5
      Android  com.gluone.sdk.vendor.yuwell  +  com.yuwell.cgm:sdk-iraq (local Maven repo in android/libs-repo)
      iOS      Classes/Vendor/Yuwell          +  Frameworks/libCGMAlgo.a
```

| Path | What it is |
|---|---|
| `lib/gluone_sdk.dart` | Public Dart API, models and events |
| `android/src/main/kotlin/com/gluone/sdk/core` | Platform-free engine core (unit-tested on the JVM) |
| `android/src/main/kotlin/com/gluone/sdk/android` | Android Bluetooth, service, storage, alerts, NFC |
| `android/src/main/kotlin/com/gluone/sdk/vendor/yuwell` | Yuwell adapters (`YuwellProtocol`, `YuwellAlgorithm`) |
| `android/src/main/kotlin/com/gluone/sdk/GluOneSdkPlugin.kt` | Flutter bridge |
| `ios/Classes/*.swift` | iOS engine and Flutter bridge (`GluOneSdkPlugin`) |
| `ios/Classes/Vendor/Yuwell` | Yuwell adapters, Objective-C bridge and SDK headers |

## Quick start

```yaml
# pubspec.yaml of an app
dependencies:
  gluone_sdk:
    path: ../packages/gluone_sdk     # or a git dependency on your private repository
```

```dart
import 'package:gluone_sdk/gluone_sdk.dart';

final sdk = GluOneSdk.instance;

Future<void> start() async {
  final snapshot = await sdk.initialize();          // starts or attaches to the native engine
  if (!snapshot.sdkAvailable) {
    // Vendor library missing (e.g. iOS simulator): fall back to a demo source.
  }

  sdk.events.listen((event) {
    switch (event) {
      case CgmReadingEvent(:final reading, :final live):
        print('${reading.mgdl} mg/dL at ${reading.time} (live: $live)');
      case CgmStateEvent(:final state):
        print('link: $state');
      case CgmPairingStepEvent(:final step):
        print('pairing: $step');
      case CgmPairingFailedEvent(:final code):
        print('pairing failed: $code');                // e.g. already_bound, not_found, connect_failed
      case CgmSsnVerificationEvent():
        // Check the SSN through your server within 15 minutes (the Glu-One server does this), then call
        // sdk.applySsnUpdate(newSsn) if there is one, and sdk.markSsnVerified().
        break;
      default:
        break;
    }
  });

  await sdk.requestPermissions();
  await sdk.startPairing('5221041971');             // the 10-digit code from the QR, NFC tag or box
}
```

## API

| Call | Purpose |
|---|---|
| `initialize()`, `getState()` | Start the engine and get a `CgmSnapshot` (link state, active sensor, last reading, `sdkAvailable`) |
| `events` | Broadcast stream of `CgmEvent`s (below) |
| `permissionStatus()`, `requestPermissions()` | Bluetooth and notification permissions |
| `isBluetoothOn()`, `requestEnableBluetooth()` | Bluetooth adapter state |
| `isIgnoringBatteryOptimizations()`, `requestIgnoreBatteryOptimizations()` | Android battery exemption (keeps the engine alive) |
| `startPairing(code)`, `cancelPairing()` | Pair a new sensor (see `docs/DEVICE_PAIRING_AND_OWNERSHIP.md`) |
| `reconnect()` | Reconnect now instead of waiting for the policy |
| `endSensor(force:)` | End the active sensor (unbinds it when connected; `force` ends it locally when it's lost) |
| `readings(from, to)`, `sensors()` | Stored readings and sensor history |
| `applySsnUpdate(ssn)`, `markSsnVerified()` | Complete the SSN check after asking your server |
| `configureCloud(baseUrl:, token:)` | Let the native engine upload readings to the Glu-One server itself, also in the background; call with no arguments on sign-out |
| `exportSensorKeys()`, `importSensorKeys(map)` | Back up the running sensor's pairing, and restore it on a new phone (reconnects and fills the history) |
| `setAlertConfig(...)` | Native low, high, urgent-low and signal-loss alerts, with localised texts |
| `isNfcAvailable()`, `readNfc()`, `cancelNfc()` | Read the sensor code from the applicator |
| `exportLogs()`, `shareFile(...)`, `cacheDir()` | Support logs and file sharing |
| `deviceInfo()`, `openAppSettings()` | Diagnostics |

Events: `CgmStateEvent`, `CgmReadingEvent` (live or backfilled), `CgmBackfillEvent`, `CgmPairingStepEvent`,
`CgmPairingFailedEvent`, `CgmBoundEvent` (`restored: true` after `importSensorKeys`), `CgmSsnVerificationEvent`,
`CgmSensorEndedEvent`, `CgmSensorWarningEvent`.

### Cloud upload

After `configureCloud`, the engine posts new readings to `POST {baseUrl}/v1/sync/readings` in batches of up to
2,000, from the native side, so uploads continue while Flutter is suspended (Android: with the foreground
service; iOS: when Bluetooth wakes the app). The token is kept in the app's private preferences on Android and in
the Keychain on iOS. A `401` clears it and stops uploads until the app configures it again.

## Platform setup for any app using the SDK

Android: `minSdk 26`, `compileSdk`/`targetSdk 36`, Android Gradle Plugin 8.12.1+, Kotlin 2.2+. The plugin's manifest brings the
permissions, the `connectedDevice` foreground service, receivers and file provider.

iOS: iOS 15.5+, Bluetooth and NFC usage strings, Background Modes
"Uses Bluetooth LE accessories", NFC Tag Reading capability. Real device for the vendor algorithm.

For the Glu-One app, `app/tool/configure_platforms.py` applies all of this; see the top-level `README.md`.
The iOS pod ships a privacy manifest (`ios/Resources/PrivacyInfo.xcprivacy`).

## Adding another sensor later

The engine never calls the vendor library directly. To support a second sensor model, implement the two ports for
it (`CgmProtocol` and `CgmAlgorithm` in Kotlin, `CgmCodec` and `CgmAlgorithmPort` in Swift) in a new
`vendor/<name>` folder, add its advertisement matcher, and choose the vendor when the engine is created
(`CgmEngine.kt`, `CgmEngine.swift`).

## Tests

```bash
cd app/android && ./gradlew :gluone_sdk:testDebugUnitTest
```

41 JVM tests cover the session (pairing, reconnect, sync, gap healing, ACK rules), the GATT queue, the reconnect
policy, and the Yuwell adapter against the real `ProtocolTools` bytes.

## Licence

The Glu-One SDK code is yours. The Yuwell files inside it (`sdk-iraq` AAR, `libCGMAlgo.a`, SDK headers) remain
Yuwell's and may only be redistributed, inside your app or as part of this SDK, as your agreement with Yuwell
allows.
