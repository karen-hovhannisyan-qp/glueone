# Known issues

Found on 2026-12-28 while running the server, the portal and the Android app locally for the first time.
None of the open issues below is fixed yet. The **Task** column holds the Jira number. Issues 1 to 5, 7 and 8 are not in the
task list of 25 December 2026 (`docs/GDPR_TASKS.md`); ask the project manager for a task before starting one.

| # | Issue | Area | Priority | Task |
|---|---|---|---|---|
| 1 | [Support can disable an administrator](#1-support-can-disable-an-administrator) | Server, portal | High | None |
| 2 | [Time-in-range bar is invisible](#2-time-in-range-bar-is-invisible) | App | High | None |
| 3 | [Packages with known vulnerabilities](#3-packages-with-known-vulnerabilities) | Server, portal | High | None |
| 4 | [CI runs `gradlew` before it exists](#4-ci-runs-gradlew-before-it-exists) | CI | Medium | None |
| 5 | [Demo patient has two sensors at once](#5-demo-patient-has-two-sensors-at-once) | Demo data | Low | None |
| 6 | [Outdated docs and unfilled placeholders](#6-outdated-docs-and-unfilled-placeholders) | Docs, legal, store | Before release | GLU-17 (privacy page only) |
| 7 | [One person's journal goes into another person's account](#7-one-persons-journal-goes-into-another-persons-account) | App | Critical | None |
| 8 | [Signing in overwrites the profile on the server](#8-signing-in-overwrites-the-profile-on-the-server) | App | High | None |

## Open issues

### 1. Support can disable an administrator

- **What happens:** a `support` user can disable any other account, including an `admin`, and enable it again.
  Disabling also signs that person out everywhere.
- **Where:** `PATCH /v1/portal/users/:id` in `server/api/src/routes/portal/staff.js:84`. Only a role change is limited
  to administrators. The button in `portal/src/pages/Users.jsx:119` is shown to support too.
- **How we know:** read in the code, not tried on a running server.
- **Suggested fix:** let only an `admin` disable or enable `admin` accounts, hide the button for support, add a server
  test. **To decide:** may support disable other support accounts?

### 2. Time-in-range bar is invisible

- **What happens:** the coloured bar (low, in range, high) does not show on the Today, Glucose and Reports screens.
- **Where:** `TirBar` in `app/lib/ui/widgets/charts.dart:455`. The coloured parts of the `Row` get zero height.
- **How we know:** seen on an Android 16 emulator.
- **Suggested fix:** add `crossAxisAlignment: CrossAxisAlignment.stretch` to the `Row` (not tried yet), plus a widget
  test that checks the height.

### 3. Packages with known vulnerabilities

Reported by `npm audit` on 2026-12-28.

| Package | Severity | Used by | Fix |
|---|---|---|---|
| `vite` 8.3.6 | Critical | `portal` | Update to 8.4.6. The version is pinned, so change it in `package.json` |
| `minimatch` 11.0.5 | High | `server/api`, through `@fastify/static` | `npm audit fix` |
| `glob` 14.0.4 | Moderate | `server/api`, through `@fastify/static` | `npm audit fix` |

- The `vite` problem ([GHSA-p4f5-76q4-ffq7](https://github.com/advisories/GHSA-p4f5-76q4-ffq7)) affects a development
  server that is open to the network. Until it is updated, don't run `npm run dev` with `--host`.
- The server job in CI runs `npm audit --audit-level=high`, so it should fail until `minimatch` is updated.
- We have not checked whether the `minimatch` and `glob` problems can be reached through our server.

### 4. CI runs `gradlew` before it exists

- **What happens:** the "Glu-One SDK engine tests (JVM)" step should fail on a clean checkout, which stops the job
  before it builds the Android app.
- **Where:** `.github/workflows/ci.yml:89`. `gradlew` is git-ignored (`app/android/.gitignore`) and Flutter creates it
  only during an Android build, which is a later step.
- **How we know:** read in the workflow; CI itself was not run.
- **Suggested fix:** move the engine tests after the APK build.

### 5. Demo patient has two sensors at once

- **What happens:** Zainab's glucose line looks thick and jagged for about a day. Demo data only.
- **Where:** `server/api/src/services/demoSeed.js` creates readings for sensor `5221042000` up to now, and
  `server/api/src/services/demoFeed.js:21` adds the last 24 hours again for sensor `0000000001`.
- **Suggested fix:** don't fill in the past day when the patient already has readings for it.

### 6. Outdated docs and unfilled placeholders

- 55 placeholders in 37 files (company name, address, support contacts, legal clauses). List them with
  `python3 tools/check_placeholders.py`. They need answers from the company, not from a developer.
- `README.md:64` says the Flutter app was never compiled; it now builds for Android.
- `docs/DEVICE_PAIRING_AND_OWNERSHIP.md:43` says key backup is "not built yet", but it is in the code.
- `app/README.md` is still the Flutter template.

### 7. One person's journal goes into another person's account

- **What happens:** when someone signs out and another person signs in on the same phone, the first person's meals,
  activities and notes are uploaded into the second person's account. Their clinic then sees meals that aren't theirs.
- **Where:** `app/lib/data/journal.dart` keeps one journal for the phone, whoever is signed in. `syncJournal()` in
  `app/lib/cloud/cloud_sync.dart` uploads all of it to an account that was not used on this phone before.
- **How we know:** found on 2026-12-28 while testing GLU-1. After Ahmed signed out and Shilan signed in, Shilan's
  account held her 40 entries and Ahmed's 40, with the same ids.
- **Possibly also glucose readings:** the native uploader (`CloudUploader.kt`) sends a running sensor's readings to
  whoever is signed in. Read in the code, not tried.
- **To decide:** the sign-out text promises that readings stay on the phone. Either keep local data per account, or
  ask before mixing it with a different account. Related to GLU-15.

### 8. Signing in overwrites the profile on the server

- **What happens:** signing in sends the phone's language, diabetes type and alert thresholds to the server and
  replaces what was stored there. Followers' alerts then use the wrong limits.
- **Where:** `pushAlertSettings()` in `app/lib/cloud/cloud_sync.dart`, called from `onSignedIn()`. Nothing reads the
  server's values first.
- **How we know:** signing in as the demo user Ahmed changed the diabetes type from type 1 to type 2 and the high alert
  from 250 to 200 mg/dL.
- **Suggested fix:** on sign-in take the server's values if they exist; send the phone's only when the person changes them.

## Fixed

| Problem | Fix |
|---|---|
| `app/tool/configure_platforms.py` stopped with an error on the iOS project | Pattern now accepts the `baseConfigurationReference` line |
| Android build failed: `java.util` not found in the Gradle script | The script now adds the import |
| Android build failed: `allowBackup` conflict with Yuwell's library | The script now adds `tools:replace` |
| `app/test/widget_test.dart` was the Flutter counter template | Replaced with 4 tests of the real first launch |
| `flutter analyze` failed on 2 warnings | Removed one unused import and one unused variable |

## Not tested yet

- A real sensor over Bluetooth
- Push notifications and background alerts
- Purchases
- Anything on iOS (needs a Mac)
- The release build and the GitHub CI run
