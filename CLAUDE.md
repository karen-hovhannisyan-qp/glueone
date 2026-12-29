# Glu-One

Diabetes app for the Yuwell AT5 glucose sensor, in English, Arabic and Sorani Kurdish (`en`, `ar`, `ckb`; the last two are right-to-left).

| Path | What it is |
|---|---|
| `server/api` | Node 22+, Fastify, PostgreSQL 16, plain ESM. Also serves the built portal and the legal pages |
| `portal` | React + Vite, for staff and doctors. Builds into `server/api/public/portal` (git-ignored) |
| `app` | Flutter phone app. Demo mode simulates a sensor |
| `packages/gluone_sdk` | Bluetooth engine: Dart API, Kotlin and Swift. Yuwell's code sits behind `vendor/yuwell` |
| `docs` | Bluetooth fixes, sensor ownership, store release, GDPR tasks, known issues |

## Tasks

- Work is tracked in Jira as `GLU-N`. `docs/GDPR_TASKS.md` lists the tasks with the code they touch. Read it before starting one, and update its status when done.
- Name the branch `GLU-N-short-name`.
- Bugs without a Jira task are in `docs/KNOWN_ISSUES.md`. Check it before reporting or fixing a bug.
- Endpoints, roles and the security model are in `server/api/README.md`.

## Run

```bash
cd server && docker compose -f docker-compose.dev.yml up --build -d   # API + portal: http://localhost:8080/portal/
cd portal && npm run dev                                              # live reload, proxies /v1 to :8080
cd app && flutter run --dart-define=GLUONE_SERVER_URL=http://10.0.2.2:8080   # Android emulator
```

Demo accounts and the authenticator secret are in `README.md`. Each authenticator code works once.

## Check

```bash
cd portal && npm run check-strings && npm run build
cd app && flutter analyze --no-fatal-infos && flutter test
cd app/android && ./gradlew :gluone_sdk:testDebugUnitTest   # `gradlew` exists only after a first `flutter build apk`
```

Server tests **erase the database they connect to**. Never point `TEST_DATABASE_URL` at a database you want to keep. Use a throwaway one on the default port:

```bash
docker run -d --rm --name gluone-test-db -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_DB=gluone_test \
  -p 127.0.0.1:55432:5432 postgres:16-alpine
cd server/api && npm test
docker stop gluone-test-db
```

## Rules

- Every text change goes in all three languages: `app/lib/l10n` and the portal strings.
- Staff (`admin`, `support`) never see glucose data. Doctors see only linked patients, and every view is written to the audit log.
- Database changes go in a new numbered file in `server/api/migrations`. Never edit one that already exists.
- Don't edit Yuwell's files (`packages/gluone_sdk/android/libs-repo`, `packages/gluone_sdk/ios/Frameworks`). Call them only from the `vendor/yuwell` layer.
- The Bluetooth `0x35` ACK is always sent first, from inside the notification callback. See `docs/BLE_DISCONNECTION_REPORT.md`.
- Native project settings (app id, permissions, minSdk, entitlements) come from `app/tool/configure_platforms.py`. Change the script, then run it; a second run must change nothing.
- Personal data in a new table or column must also be covered by account deletion (`server/api/src/services/accounts.js`) and by the data export (`server/api/src/services/export.js`). Secrets and other people's data never go into the export.
- Never use real patient data on a developer machine or on staging, only the demo accounts.
- CI runs `npm audit` on the server and fails on high or critical findings. Update the package, don't silence the check.
- The brand is always written "Glu-One" in Latin letters, in every language.
- Never commit secrets: `server/.env`, `server/secrets/`, `app/android/key.properties`, keystores, `.p8` keys, Firebase files.
