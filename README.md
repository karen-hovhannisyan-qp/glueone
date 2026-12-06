# Glu-One

A diabetes app for the Yuwell AT5 (Anytime CT5) continuous glucose sensor, under your own brand, with accounts,
cloud backup, family and clinic sharing, sensor stock management and subscriptions. Flutter UI in English, Iraqi
Arabic and Sorani Kurdish (right-to-left), running on the **Glu-One SDK** (your own CGM engine for Android and
iOS), backed by your own server and a web portal for your team and doctors. The brand is written in Latin
letters, "Glu-One", in all three languages.

```
app/                         Glu-One app: screens, charts, journal, reports, alerts, account, sharing, Plus, l10n
  tool/configure_platforms.py  turns `flutter create` output into the store-ready Android and iOS projects
  fastlane/                  store uploads and the English/Arabic listings (metadata/)
  branding/                  app icon, Android adaptive/themed icons, Play feature graphic (SVG sources + PNGs)
packages/gluone_sdk/         Glu-One SDK: Flutter plugin + Kotlin/Swift engines, Yuwell vendor layer, cloud upload
server/api/                  Glu-One server (Node + PostgreSQL): accounts, sync, sharing, sensors, SSN, purchases
server/docker-compose.yml    server + database + automatic HTTPS, for your own machine
portal/                      web portal for your team (users, sensor stock, clinics, billing) and doctors (reports)
.github/workflows/           CI on every push; signed releases to Google Play and TestFlight
docs/STORE_RELEASE.md        step by step: accounts, keys, store setup, questionnaires, review, updates
docs/DEVICE_PAIRING_AND_OWNERSHIP.md   how a sensor becomes a Glu-One sensor
docs/BLE_DISCONNECTION_REPORT.md       why the Yuwell demos disconnect, and what this engine does instead
tools/check_placeholders.py  lists the [PLACEHOLDERS] left in legal pages and listings
```

## How the pieces fit

```
 Phone: Glu-One app ──Bluetooth── AT5 sensor
   │  native engine uploads readings (also in the background)
   │  account, sensor key backup, journal, sharing, purchases
   ▼
 Your server (server/api) ──── Yuwell SSN server (whitelisted IP)
   │      │      └──────────── Apple / Google: purchase checks and notifications, Firebase push
   │      └─ /privacy /terms /support /delete-account
   ▼
 Portal (/portal/): your team manages users, sensor stock, clinics, subscriptions;
                    doctors see reports of patients who shared with their clinic
```

- **Accounts and backup.** Sign-up with explicit health-data consent. The sensor's pairing keys are backed up
  (encrypted with `SENSOR_KEY_SECRET`), so signing in on a new phone reconnects the running sensor and restores its
  history. Readings and the meal journal sync to the account.
- **Sharing.** Family members follow with an invite code and get push alerts (urgent low, low, high, no data).
  Clinics get a code too; their doctors see the standard report (time in range, AGP, daily traces) in the portal.
  Staff never see glucose; every doctor view is in the audit log.
- **Sensor stock and activation.** Import sensor serials in the portal; with `ACTIVATION_REQUIRED=true` only
  stocked sensors can be paired, each by one account.
- **Subscriptions.** Glu-One Plus through Apple in-app purchase and Google Play Billing, verified on the server,
  with store notifications for renewals and refunds. Free: glucose, alerts, reports, backup, clinic sharing,
  2 family followers. Plus: 10 followers, full cloud history, priority support.
- **Store requirements built in:** in-app and web account deletion, privacy policy and terms pages, auto-renewal
  disclosure, restore purchases, purpose strings, privacy manifest, export-compliance answer, App Review demo feed.

## What was verified, and what still needs a real build

| Part | Status |
|---|---|
| Server (accounts, sync, sharing, alerts, sensors, SSN, purchases, portal API, account deletion, review demo feed) | 25 tests pass against PostgreSQL |
| Portal | Builds; all three languages checked by script; screens reviewed in English and Arabic |
| Account deletion web page | Tested end to end in a browser against the running server, English and Arabic |
| Android engine core | 41 JVM tests pass, including byte-level checks against the real Yuwell `ProtocolTools` |
| Android plugin (all Kotlin, including cloud upload and key backup) | Compile-checked against Android API stubs |
| Platform setup script | Tested on a project shaped like `flutter create` output, twice (second run changes nothing) |
| Flutter app (Dart) | Not compiled here (no Flutter SDK in the build environment). Imports and all 438 l10n keys in three languages checked by script. The CI workflow runs `flutter analyze`, `flutter test` and an Android build on the first push |
| iOS engine (Swift/ObjC) | Not compiled here (needs Xcode). The CI workflow builds it on macOS |
| Bluetooth behaviour on hardware | Needs a field test with real sensors (checklist below) |

**First thing to do:** push to GitHub and let the CI workflow run. Fix anything `flutter analyze` or the iOS build
reports before the first release build.

## Preview locally (one command)

You need [Docker Desktop](https://www.docker.com/products/docker-desktop/) (Mac or Windows) or Docker on Linux.

```bash
cd server
docker compose -f docker-compose.dev.yml up --build
```

The first start takes a few minutes (it builds the portal and the server). When the log shows
`demo data created`, open **http://localhost:8080/portal/**:

| Sign in as | Email | Password | Authenticator |
|---|---|---|---|
| Administrator | `admin@gluone.demo` | `demo-password` | add the secret `JBSWY3DPEHPK3PXP` to Google/Microsoft Authenticator, or use the code the app shows |
| Support | `support@gluone.demo` | `demo-password` | same secret |
| Doctor (clinic view) | `doctor@gluone.demo` | `demo-password` | same secret |

App accounts for the phone app (Settings → Account → Sign in, server `http://<your Mac's IP>:8080`):
`zainab@gluone.demo`, `ahmed@gluone.demo`, `shilan@gluone.demo`, `mustafa@gluone.demo`, `mum@gluone.demo`,
all with the password `demo-password`. Zainab receives new simulated readings every 3 minutes, and "mum" follows
her, so the family view is live.

Stop with Ctrl+C. `docker compose -f docker-compose.dev.yml down -v` deletes the data; the next start seeds it
again. This preview uses a fixed key and plain http: never expose it to the internet.

## Run it locally (developers)

App in demo mode (a simulated sensor drives every screen; it starts automatically where the Yuwell SDK isn't
available, such as the iOS Simulator, and can be switched on in Settings):

```bash
cd app
flutter create --org com.gluone --project-name gluone --platforms android,ios .   # adds android/ and ios/
python3 tool/configure_platforms.py                                               # IDs, permissions, icons
flutter run --dart-define=GLUONE_SERVER_URL=http://10.0.2.2:8080                  # server on your computer
```

Server and portal:

```bash
cd server/api && npm ci
DATABASE_URL=postgres://... SENSOR_KEY_SECRET=$(openssl rand -base64 32) node src/seed-demo.js   # empty database only
DATABASE_URL=postgres://... SENSOR_KEY_SECRET=... npm start                                      # http://localhost:8080
cd ../../portal && npm ci && npm run dev                                                         # http://localhost:5173/portal/
```

The demo seed prints the portal accounts (password `demo-password`, authenticator secret `JBSWY3DPEHPK3PXP`).
Without `GLUONE_SERVER_URL` the app shows a server address field in Settings; store builds set it and hide the field.

## Deploy the server

```bash
cd server
cp .env.example .env            # every setting is explained in the file
docker compose up -d --build    # PostgreSQL, the API with the portal, and Caddy for HTTPS
```

Then give Yuwell the server's public IP for the SSN whitelist. The server's own README (`server/api/README.md`)
lists the endpoints, roles and security model.

## Release to the stores

Everything is in **`docs/STORE_RELEASE.md`**: the accounts you need (organisation accounts; Google requires one
for medical apps), the keys and where they go, Firebase for push, in-app purchase products, the Data safety and
App Privacy answers, what reviewers see without a sensor, screenshots, and releasing updates. In short: set the
GitHub secrets and variables, then run **Release Android** and **Release iOS** from the Actions tab, or push a
tag like `v1.0.0`.

## Tests

```bash
cd server/api && npm test                                      # needs PostgreSQL; TEST_DATABASE_URL to override
cd portal && npm run check-strings && npm run build
cd app && flutter analyze && flutter test                      # stats, meal grading, units, code parsing, l10n keys
cd app/android && ./gradlew :gluone_sdk:testDebugUnitTest      # Kotlin engine (after flutter create)
```

All of these run in CI on every push (`.github/workflows/ci.yml`), plus an iOS device build on `main`.

## Field-test checklist for the Bluetooth fix

Run each with a real AT5 for at least one full night. The engine's own log (Settings → Export logs) records every
connect, disconnect status code, ACK and backfill, so a failure can be traced afterwards.

- Walk out of range for 10 to 30 minutes and come back. Expect reconnection within about a minute and the gap
  filled from the sensor's history.
- Screen off overnight with the phone on the far side of the body. Expect no gaps longer than a few readings.
- Turn Bluetooth off and on. Restart the phone (Android restarts the engine at boot).
- iOS: leave the app in the background overnight (state restoration relaunches it for Bluetooth events). After a
  force-quit iOS won't relaunch it until it is opened, which is why the app asks people not to; on reopening, expect
  reconnection and backfill.
- Android phones known for aggressive battery management (Xiaomi, Oppo, Huawei, Samsung): with and without the
  battery-optimisation exemption the app asks for.
- Pair, then check the SSN verification completes within 15 minutes (with and without mobile data).
- New phone: sign in on a second phone while a sensor runs; expect it to reconnect and fill in the history. Then
  check the first phone no longer connects (only one phone should talk to a sensor at a time).
- Family alerts: follow the wearer from a second phone, lock it, and check urgent-low and no-data alerts arrive.

## Before release

- Pair sensors in Glu-One only, and tell users to remove the Yuwell Anytime app or never pair in it. A sensor
  stays with the app that started it (`docs/DEVICE_PAIRING_AND_OWNERSHIP.md`).
- Get Yuwell's written permission to sell the sensor under the Glu-One name and to ship their SDK files inside
  your app and SDK (OEM or white-label agreement).
- A CGM display app with alarms is likely to be regulated as medical-device software in your markets. Check with
  your regulatory adviser before distribution; the stores ask (`docs/STORE_RELEASE.md`, step 0).
- Have native speakers review the Arabic and Kurdish text, especially the medical wording and alert messages.
  Kurdish uses the Sorani (Arabic-script) spelling throughout.
- Have a lawyer review the privacy policy and terms (`server/api/public/legal`), then fill every placeholder
  (`python3 tools/check_placeholders.py`).
- Confirm with Yuwell how interface 2 should be called when there is no new SSN. The server currently reports
  `updateResult: true` with the old SSN as the new one (`app/lib/cgm/controller.dart`, sent through `/v1/ssn/report`).

## Licences

IBM Plex Sans and IBM Plex Sans Arabic are under the SIL Open Font License (`app/assets/fonts/OFL-*.txt`, also
used by the portal). The Glu-One code is yours. The Yuwell SDK files are Yuwell's and are included as delivered.
