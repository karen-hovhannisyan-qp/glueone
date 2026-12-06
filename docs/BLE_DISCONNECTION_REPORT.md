# Why the Yuwell AT5 CGM "sometimes disconnects" — root causes and fixes

Scope: the Yuwell demo code delivered on 2026‑01‑12
(`Android/DEMO/cgm_anytime_clinical_dev-vendor-release_Iraq_AT5` and `IOS/develop_Iraq/Iraq/DEMO`).
The SDK itself (`ist.com.sdk.*`, `libCGMAlgo.a`) only encodes/decodes commands and runs the algorithm —
it contains **no Bluetooth code**, so every connection problem below lives in the demo app code
that most integrators copy.

The single most important protocol rule (SDK guide §3.4.2):

> After successful init, the CGM pushes data every 3 minutes. **The app must respond with the 0x35 ACK,
> or the CGM disconnects.**

Both demos break this rule in specific situations. That alone explains "it works for hours, then drops,
then drops again" — a missed point causes a gap, the gap path skips/cancels the ACK, the CGM drops the
link, the reconnect starts a resend, the resend path skips the ACK again, and so on.

---

## Android demo (`cgmblelibary/.../ble/`)

| # | Defect | Where | Effect |
|---|--------|-------|--------|
| A1 | **The 0x35 ACK can be cancelled before it is sent.** All writes share one slot (`mCharacteristic`) and one RxJava retry timer. The ACK is scheduled at +100 ms; any other write in that window calls `dispose()` and silently kills it. `push_glucose()` triggers exactly such a write (0x37 pull) whenever the point is a duplicate, the algorithm returns DATA_LOST, or the previous point is missing (`getPocGlucose()` returns `null`). | `ManageGattCallback.java:684`, `:896`, `:967‑981`; `BleGattCallback.java:675`, `:790‑801` | CGM disconnects ~seconds later. Most likely right after any gap — so one lost packet cascades into repeated drops. |
| A2 | **App force-closes the link after 3.3 s without a matching reply.** `intervalRange` writes at 100/900/1700/2500/3300 ms and on the 5th attempt calls `closeGatt()` immediately — `close()` without `disconnect()`, so no state callback fires. | `BleGattCallback.java:773‑777` | Any slow response (busy radio, Wi‑Fi coexistence, smartwatch on the same phone) ends the connection from the phone side. |
| A3 | **Replies are dropped when a push interleaves.** A reply is accepted only if its first byte equals the *last* written command. Because the ACK overwrites `mCharacteristic`, a 0x37 reply arriving after an ACK is logged as "Data mismatch" and discarded → retry → A2. | `BleGattCallback.java:299‑316` | History sync stalls, then forced close. |
| A4 | **No GATT operation queue.** Writes are issued from the binder thread, an RxJava IO thread and the main thread; the return value of `gatt.writeCharacteristic()` is ignored (Android allows one outstanding GATT operation — a second one returns `false` and is lost). `requestConnectionPriority()` is called before *every* retry, which itself occupies the stack and starts a new link-layer parameter update each time. | `BleGattCallback.java:750‑782`, `:762` | Lost commands, and on some chipsets repeated connection-parameter updates terminate the link (status 8/22/59). |
| A5 | **Notification enable writes every descriptor.** The loop writes `ENABLE_NOTIFICATION_VALUE` into *all* descriptors (not only CCCD 0x2902) back‑to‑back without waiting, and `onDescriptorWrite` ignores `status`. | `BleGattCallback.java:584‑611`; `ManageGattCallback.java:486` | Protocol can start twice, or start with notifications not actually enabled → no replies → A2. |
| A6 | **Fast reconnect is disabled after any real disconnect.** On any non‑zero status (8 = supervision timeout, the normal "walked away / body shadowing" case; 19; 22; 133) `targetDevice` is set to `null`. | `BleGattCallback.java:157` | "Cache" reconnect can never run; every drop waits for the scan cycle. |
| A7 | **Reconnection depends on app timers and short scans.** Reconnect = RxJava `interval` (40 s) + 6‑second scans + `connectGatt(autoConnect=false)` (≈30 s hardware timeout). RxJava timers are not wake‑up alarms: in Doze/screen‑off they fire late or not at all. | `ReconnectManagement.java:285`, `:341`; `ManageScanCallback.java:344`; `BleGattCallback.java:351` | After a drop at night the app may stay disconnected for a long time. |
| A8 | **Heavy work on the Bluetooth callback thread.** Room queries, the algorithm, and the recursive history loop (`nextTask → pull_glucose → finishTask → nextTask …`, up to 30 points) run synchronously inside `onCharacteristicChanged`. `LineUpTaskGlucoseProcess` uses an unsynchronised `LinkedList` from several threads. | `ManageGattCallback.java:873‑931`; `LineUpTaskGlucoseProcess.java` | Delayed ACKs and callbacks; race conditions. |
| A9 | **Stale callbacks corrupt state.** One singleton callback serves every `BluetoothGatt` instance and never checks `gatt == mBluetoothGatt`. | `BleGattCallback.java:130‑162` | A late callback from an old connection can null out the new one. |
| A10 | **Foreground service will be killed after 6 h on modern Android.** The service is typed `connectedDevice|dataSync`. For apps targeting Android 15+ (Google Play now requires API 36 for new apps/updates), `dataSync` services get 6 h per 24 h, then `onTimeout()`. `onDestroy()` also tries to restart a foreground service from the background (not allowed since Android 12), and `onUnbind()` nulls the singleton while the service keeps running. | `cgmblelibary/src/main/AndroidManifest.xml`; `NotificationTool.java:103`; `BleService.java` `onDestroy/onUnbind` | Silent loss of the background connection every day. |
| A11 | The 20 s connect timeout only calls `disconnect()` on a GATT that may not be connected yet, which on many phones produces no callback and leaks the GATT client until the next attempt. | `ManageGattCallback.java:1100‑1114` | Accumulated GATT clients → status 133. |
| A12 | Timestamps are chained from the previous record (`time = previous + 3 min`), so a missing predecessor makes the new point impossible to store. The guide defines `time = bindTime + (glucoseId + 1) × 3 min`. | `GattTool.java:156‑176` | Gaps turn into lost data and trigger A1. |

## iOS demo (`KLTBluetoothManager.m`)

| # | Defect | Line | Effect |
|---|--------|------|--------|
| I1 | **ACK is skipped** when a push arrives during resend (`status == ResendStart || isInResend` → `return`), when the push ID is ahead (gap → only a pull is sent), and for duplicates. The ACK is only sent on the "perfect" path, and only *after* the database write and UI delegates. | 760, 796‑799, 822 | Same as A1 — CGM drops the link after any gap. |
| I2 | **`isInResend` can get stuck at YES.** It is set on every connect and cleared only when a 0x37 reply comes back empty. Writes are `WithoutResponse` with no timeout or retry anywhere, so one lost 0x37 (or a reply whose first ID doesn't match, line 731 — then nothing is sent at all) leaves every later push un‑ACKed. | 208, 723‑749 | Disconnect every ~3 min, reconnect, stuck again: the classic "keeps dropping" loop. |
| I3 | **Reconnect is permanently disabled after a failed connect.** `didFailToConnectPeripheral` calls `terminateBLEConnection` (sets `autoReconnectEnable = NO`) and then checks `autoReconnectEnable` → never reconnects. Same after any protocol error path (`resetBleSensorData`). | 214‑220, 949 | One failed connection attempt (common at the edge of range) ends reconnection until the user restarts. |
| I4 | **Protocol starts before notifications are on.** `requestConnectCT5` runs right after `setNotifyValue:YES`, not in `didUpdateNotificationStateForCharacteristic`. | 278‑287 | First reply can be lost → I2. |
| I5 | **No state preservation & restoration.** `CBCentralManager` is created without `CBCentralManagerOptionRestoreIdentifierKey`. When iOS terminates the app in the background, Bluetooth events can no longer relaunch it. | 68 | Data stops until the user opens the app. |
| I6 | All callbacks and Core Data saves run on the main queue. | 68 | UI work delays BLE handling. |

---

## What the new engine does instead (both platforms)

1. **ACK at the link layer, first, always.** Every 0x35 notification is acknowledged inside the Bluetooth
   callback, before parsing, with highest queue priority — duplicates, gaps, during sync, during bind. It
   never shares a slot with other commands and can't be cancelled.
2. **One serial GATT queue.** Exactly one GATT operation in flight; every operation waits for its callback
   or a timeout; return codes are checked; "busy" is retried. No connection-priority spam.
3. **Request/response matched by opcode,** with a separate slot for the single outstanding protocol request,
   so interleaved pushes no longer cause mismatches. Timeouts retry the same command; after the last retry
   the engine either moves on (idempotent pulls/low‑power) or performs a *graceful* `disconnect()` that goes
   through the normal reconnect path — never a silent `close()`.
4. **CCCD only (0x2902),** written once, status checked; the protocol starts only after it succeeds.
5. **Deterministic timestamps** (`bind + (id+1)·3 min`) and contiguous raw storage, so gaps never block a
   point and the full‑recalculation arrays always line up.
6. **Gap healing:** a push ahead of the stored maximum → ACK, then pull from `max+1` in batches of
   `min(45, (MTU‑4)/15 − 1)`; a 7‑minute "no push" watchdog probes with a pull and only then reconnects.
7. **Reconnection the OS can do for you.**
   - Android: immediate direct connect for brief drops, then a persistent `autoConnect=true` connection
     (handled by the Bluetooth controller, no timeout, works in Doze), plus a 5‑minute
     `setAndAllowWhileIdle` watchdog that runs a short filtered scan if the device isn't cached. Stale
     callbacks are ignored by identity. Foreground service type `connectedDevice` only.
   - iOS: a pending `connect()` that never times out, re‑issued on every disconnect/failure, state
     restoration enabled, dedicated serial queue, protocol starts after the notify state is confirmed.
8. **Heavy work off the radio thread** on one serial worker with a short partial wake lock, so ACKs and
   callbacks are never delayed by the algorithm or the database.

## Things the code cannot fix (physics / environment)

- 2.4 GHz is absorbed by the body. Phone in the back pocket on the opposite side of the arm sensor will
  still cause supervision timeouts (status 8). The engine makes these short and back‑fills the gap.
- OEM battery managers (Xiaomi, Huawei, Oppo, Samsung "deep sleep") can still kill apps. The app asks for
  battery-optimisation exemption and shows OEM-specific guidance; keep that onboarding step.
- The guide's "status 257 → clear Bluetooth cache": the engine calls the hidden `BluetoothGatt.refresh()`
  on 129/257 or when the service isn't found, then reconnects.
