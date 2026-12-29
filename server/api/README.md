# Glu-One server

Node 22 + Fastify + PostgreSQL. Serves the app API (`/v1`), the portal (`/portal/`), the public legal pages and
the store webhooks. It also replaces the earlier stand-alone SSN relay: the Yuwell SSN client lives in
`src/vendor/yuwell`.

## Run

```bash
npm ci
DATABASE_URL=postgres://user:pw@host/gluone SENSOR_KEY_SECRET=$(openssl rand -base64 32) npm start
```

Migrations run at start. In production use `server/docker-compose.yml` (PostgreSQL, this server, Caddy for
HTTPS); every setting is explained in `server/.env.example`. On first start, `BOOTSTRAP_ADMIN_EMAIL` and
`BOOTSTRAP_ADMIN_PASSWORD` create the first portal administrator.

| Script | Purpose |
|---|---|
| `npm start` | the server |
| `npm test` | 53 tests against a throwaway PostgreSQL database (`TEST_DATABASE_URL`) |
| `npm run seed:demo` | demo staff, clinic, doctor, patients with 14 days of readings, sensor stock (empty database only) |
| `node src/seed-review.js` | App Review accounts on any database, see `docs/STORE_RELEASE.md` step 1.8 |

## Security model

- **App sessions:** opaque bearer tokens (180 days), stored as SHA-256 hashes. Passwords: scrypt.
- **Portal sessions:** HttpOnly, SameSite=Strict cookie (12 hours) plus a required `X-Glu-Portal: 1` header on
  every change (blocks cross-site requests). Portal roles must use an authenticator app (TOTP).
- **Roles:** `user` (patients and family), `clinician` (doctors), `support`, `admin`. Support and admin see
  accounts, sensors and subscriptions, never glucose. Doctors see readings only of patients who shared with their
  clinic, and every view is written to `audit_log`.
- **Sensor key backups** are encrypted with AES-256-GCM (`SENSOR_KEY_SECRET`), bound to the serial and the account.
  Losing the secret makes existing backups unreadable; keep a copy.
- **Account deletion** (`DELETE /v1/me`, the web page `/delete-account`, or an admin in the portal for email
  requests) removes the account and all its data; sensor stock rows stay without the person.
- **Health-data consent** (GDPR Art. 7(3)) can be withdrawn without deleting the account. While
  `users.health_consent_withdrawn_at` is set, uploads and changes to diabetes type or alert thresholds are refused with
  `403 consent_withdrawn`, no alert is stored or sent, and followers and doctors see the person without any health data.
  Sign-in, billing, sensors, SSN verification, reading one's own data and the export keep working. Existing data stays
  until the person deletes it (`DELETE /v1/me/health-data`, with the password). Code that writes health data must go
  through `withHealthConsent` in `src/services/consent.js`. Withdrawal, consent and deletion are in the audit log.
  A deletion sets `users.health_data_deleted_before` to the time of the withdrawal: phones still hold older entries, and
  the server skips them if consent is given again.
  A phone that is refused pauses its uploads. With each new reading it sends an empty `POST /v1/sync/readings`, which
  answers `403` or `200`, so uploads and family alerts resume by themselves after consent is given on another phone.
- **Data export** (`GET /v1/me/export`, GDPR Art. 15 and 20) returns the signed-in person's own data, all of it
  whatever their plan: one JSON file, or a zip with one CSV file per table (UTF-8, times in UTC). It is streamed in
  pages, holds no secrets, and names other people only while a share with them is active. Three downloads per hour
  for each format (`429 export_limited`); a failed one doesn't count, up to five attempts. Each is written to `audit_log`
  as `user.export` or `user.export_failed`. The exported columns are listed in `src/services/export.js`. Trend codes:
  2 rising fast, 1 rising, 0 steady, -1 falling, -2 falling fast, -3 falling fast and low, 10 none.
- Rate limits on sign-in, sign-up and password reset; Helmet security headers and a strict content security policy.

## Endpoints

App (`Authorization: Bearer <token>`):

| Area | Endpoints |
|---|---|
| Account | `POST /v1/auth/signup`, `login`, `logout`, `password/forgot`, `password/reset`, `password/change`; `GET/PATCH/DELETE /v1/me`; `GET /v1/me/export?format=json\|csv`; `POST /v1/me/consent/withdraw`, `POST /v1/me/consent`, `DELETE /v1/me/health-data` |
| Push | `POST /v1/devices`, `/v1/devices/unregister` |
| Sensors | `POST /v1/sensors/activate` (stock check before pairing), `/v1/sensors/:serial/paired`, `/v1/sensors/:serial/ended`; `PUT /v1/sensors/:serial/keys`, `GET /v1/sensors/keys` (backup and restore); `GET /v1/sensors` |
| SSN (Yuwell) | `POST /v1/ssn/check`, `/v1/ssn/report`; `GET /v1/time` |
| Sync | `POST/GET /v1/sync/readings`, `POST/GET /v1/sync/journal` |
| Sharing | `POST/GET /v1/shares`, `DELETE /v1/shares/:id`, `POST /v1/shares/accept`; `GET /v1/following`, `GET /v1/following/:ownerId/readings`, `PATCH/DELETE /v1/following/:shareId` |
| Plans | `GET /v1/plans`, `POST /v1/purchases/apple`, `POST /v1/purchases/google` |
| Webhooks | `POST /v1/webhooks/apple` (App Store Server Notifications V2), `POST /v1/webhooks/google?token=` (Play RTDN via Pub/Sub) |

Portal (cookie session): `/v1/portal/login`, `logout`, `me`, `totp/setup`, `totp/enable`, `stats`, `users` (list,
detail, update, password reset, grant plan, delete), `staff`, `sensors` (list, detail, update, import), `clinics`
(and members), `subscriptions` (and revoke), `plans`, `audit`, and for doctors `patients` (link with a code,
summary, readings, remove).

Public: `/healthz`, `/privacy`, `/terms`, `/support`, `/delete-account` (short links to `/legal/*.html`, the
query string such as `?lang=ar` is kept), `/portal/`.

## Background jobs

- **Follower alerts** (`src/services/alerts.js`): after each upload, urgent low (< 55 mg/dL), low and high (the
  wearer's thresholds) go to followers by push, with repeat limits; a periodic check sends "no new readings" after
  `FOLLOWER_SIGNAL_LOSS_MINUTES`.
- **Demo feed** (`src/services/demoFeed.js`): only when `DEMO_FEED_EMAILS` is set, adds simulated readings every
  3 minutes for those demo accounts, for store reviewers.
