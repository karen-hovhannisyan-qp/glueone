# GDPR tasks

The privacy work planned for the server, the portal and the app. **Jira is the source of truth** for descriptions,
priority and status; this page links each task to the code. Based on "GluOne GDPR Technical Documentation" (8 December
2026, task list added 25 December 2026).

Glucose readings, the journal, alert events, diabetes type and alert thresholds are health data (GDPR Art. 9).

## Tasks for a developer

| Task | What | Where in the code (paths under `server/api` unless noted) | Status |
|---|---|---|---|
| GLU-1 | Personal data export | `src/services/export.js`, `src/routes/me.js`, `app/lib/cloud/data_export.dart` | Done |
| GLU-2 | Withdraw health-data consent without deleting the account | `src/services/consent.js`, `src/routes/me.js`, `app/lib/ui/screens/account/consent_screen.dart` | Done in code, waiting for review |
| GLU-3 | Ask for consent again when `CONSENT_VERSION` changes | `src/config.js`, `app/lib/cloud/account.dart` (has its own copy of the version) | Open |
| GLU-4 | Let users change their email address | `src/routes/me.js` | Open |
| GLU-5 | Scheduled data retention jobs | new job; tables `sessions`, `password_resets`, `shares` (invites), `alert_events`, `ssn_log`, `readings`, `journal` | Open |
| GLU-6 | Anonymise the audit log after its retention period | table `audit_log`, `audit()` in `src/http.js` | Open |
| GLU-7 | Keep only the needed fields of store purchase records | `subscriptions.raw`, `src/services/plans.js`, `apple.js`, `google.js` | Open |
| GLU-8 | Notify and delete inactive accounts | new job, `src/services/accounts.js`, `mailer.js` | Open |
| GLU-9 | Stop sending the user's phone or email to Yuwell | `telOrEmail` in `src/routes/sensors.js`, `src/vendor/yuwell/client.js` | Open |
| GLU-10 | Remove names and glucose values from push notifications | `src/services/alerts.js`, `src/services/i18n.js` | Open |
| GLU-11 | Encrypted, automated database backups | `server/docker-compose.yml` | Open |
| GLU-12 | Encrypt the database volume at rest | production host, `server/docker-compose.yml` | Open |
| GLU-13 | Docker log rotation | `server/docker-compose.yml` | Open |
| GLU-14 | Re-encryption script for rotating `SENSOR_KEY_SECRET` | `src/security.js`, `sensor_keys.key_version`, `users.totp_secret` | Open |
| GLU-15 | Protect health data stored on the phone | `app/lib/data`, `packages/gluone_sdk` (`SqliteSensorStore.kt`, iOS store) | Open |
| GLU-16 | Limit followers to readings from after sharing started | `GET /v1/following/:ownerId/readings` in `src/routes/shares.js` | Open |

## Tasks that need the owner or a lawyer

| Task | What | Status |
|---|---|---|
| GLU-17 | Fill the privacy page placeholders (`python3 tools/check_placeholders.py` lists them) | Open |
| GLU-18 | Write the DPIA, record of processing and breach runbook | Open |
| GLU-19 | Sign data processing and data-sharing agreements | Open |

## Before starting a task

- **GLU-3** can use what GLU-2 added: `POST /v1/me/consent` with the new version stores `consent_version` and
  `consent_at`, also when consent was never withdrawn. `publicUser` doesn't return the stored version yet.
- **GLU-2**, two questions for the project manager. Does the client confirm that existing data is kept after a
  withdrawal and deleted only as a separate step? Is it right that family and doctors don't see the earlier data either?
  The GDPR document describes sharing as a separate consent for each share.
- **GLU-5, GLU-6 and GLU-8** all need a scheduled job. Build one and share it. The retention periods are a decision for
  the owner; the document suggests 90 days for alert events, 1 year for `ssn_log` and 1 to 2 years for `audit_log`.
- **GLU-1** covers the list in the task, plus sensor checks (`ssn_log`) and clinic memberships. Not
  exported, a question for the project manager: sign-in history (`sessions`: IP, device) and who viewed the person's
  data (`audit_log`).
- **GLU-6** must leave the last hour of `user.export` entries intact: they count towards the limit of the
  data export.
- **GLU-15** should know that the app deletes its temporary export file after saving, or at the next app start
  (`DataExport.cleanUp`). The copy the person saved is theirs and stays.
- **GLU-17:** the privacy page tells people to ask for a copy of their data by email. It can now point to
  Account → Download my data. The sentence about withdrawing consent changed with GLU-2 and needs the lawyer's check.
- **GLU-14** must cover the staff authenticator secrets too: they are encrypted with the same key as the sensor backups.
