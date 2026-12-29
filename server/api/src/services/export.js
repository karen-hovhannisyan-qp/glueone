// "Download my data" (GDPR Art. 15 and 20): everything stored about one person, as one JSON file or as a zip with one
// CSV file per table. Rows are read in pages and sent as they arrive, so a long history never sits in memory and no
// database connection is held while a slow phone downloads.
//
// Every column is named here on purpose. Never export: password hash, authenticator secret, sensor keys, session or
// push tokens, invite codes, sensor SSN, staff notes, raw store payloads, or a label another person wrote.
import { Readable } from 'node:stream';

import yazl from 'yazl';

import { HttpError, audit } from '../http.js';

// Small enough that preparing one page doesn't hold up other people's requests.
const PAGE = 2000;
// More than one, because the server can't see whether a file reached the phone: behind the proxy a download that broke
// off can look complete, and the app can be closed before the file is saved.
const DOWNLOADS_PER_HOUR = 3;
const MAX_ATTEMPTS_PER_HOUR = 5;

/** Yields pages of rows; `cursorOf(row)` gives the parameters after the user id for the next page. */
async function* paged(db, sql, userId, first, cursorOf) {
  let cursor = first;
  for (;;) {
    const { rows } = await db.query(`${sql} limit ${PAGE}`, [userId, ...cursor]);
    if (rows.length) yield rows;
    if (rows.length < PAGE) return;
    cursor = cursorOf(rows.at(-1));
  }
}

async function* all(db, sql, userId) {
  const { rows } = await db.query(sql, [userId]);
  if (rows.length) yield rows;
}

// `columns` is what leaves the server: a column selected only for paging is not exported.
const PROFILE = {
  name: 'profile',
  columns: ['email', 'name', 'phone', 'language', 'role', 'diabetesType', 'alertLowMgdl', 'alertHighMgdl', 'alertUrgentLowMgdl', 'consentVersion', 'consentAt', 'healthConsentWithdrawnAt', 'healthDataDeletedBefore', 'createdAt', 'lastLoginAt'],
  pages: (db, userId) => all(db,
    `select email, name, phone, language, role, diabetes_type as "diabetesType", alert_settings->'lowMgdl' as "alertLowMgdl",
            alert_settings->'highMgdl' as "alertHighMgdl", alert_settings->'urgentLowMgdl' as "alertUrgentLowMgdl",
            consent_version as "consentVersion", consent_at as "consentAt", health_consent_withdrawn_at as "healthConsentWithdrawnAt",
            health_data_deleted_before as "healthDataDeletedBefore",
            created_at as "createdAt", last_login_at as "lastLoginAt"
       from users where id = $1`, userId),
};

const TABLES = [
  {
    name: 'readings',
    columns: ['sensorSerial', 'time', 'mgdl', 'trend', 'errorCode'],
    pages: (db, userId) => paged(db,
      `select sensor_serial as "sensorSerial", glucose_id as "id", t as "time", mgdl, trend, error_code as "errorCode"
         from readings where user_id = $1 and (sensor_serial, glucose_id) > ($2, $3) order by sensor_serial, glucose_id`,
      userId, ['', -1], (r) => [r.sensorSerial, r.id]),
  },
  {
    name: 'journal',
    columns: ['kind', 'time', 'title', 'mealType', 'carbs', 'minutes', 'note', 'deleted', 'updatedAt'],
    // The cursor keeps the database's microseconds, which a JavaScript date would drop.
    pages: (db, userId) => paged(db,
      `select id, t::text as "cursor", kind, t as "time", title, meal_type as "mealType", carbs, minutes, note, deleted, updated_at as "updatedAt"
         from journal where user_id = $1 and ($2::timestamptz is null or (t, id) > ($2::timestamptz, $3::uuid)) order by t, id`,
      userId, [null, null], (r) => [r.cursor, r.id]),
  },
  {
    name: 'alertEvents',
    columns: ['kind', 'time', 'mgdl'],
    pages: (db, userId) => paged(db,
      'select id, kind, at as "time", mgdl from alert_events where user_id = $1 and id > $2 order by id',
      userId, [0], (r) => [r.id]),
  },
  {
    // The other person's name and email are shown only while the share is active, as in GET /v1/shares.
    name: 'shares',
    columns: ['kind', 'status', 'label', 'alerts', 'followerName', 'followerEmail', 'clinicName', 'createdAt', 'acceptedAt', 'revokedAt'],
    pages: (db, userId) => all(db,
      `select s.kind, s.status, s.label, s.alerts, f.name as "followerName", f.email as "followerEmail", c.name as "clinicName",
              s.created_at as "createdAt", s.accepted_at as "acceptedAt", s.revoked_at as "revokedAt"
         from shares s left join users f on f.id = s.follower_id and s.status = 'active'
              left join clinics c on c.id = s.clinic_id
        where s.owner_id = $1 order by s.created_at`, userId),
  },
  {
    name: 'following',
    columns: ['patientName', 'status', 'alerts', 'acceptedAt', 'revokedAt'],
    pages: (db, userId) => all(db,
      `select p.name as "patientName", s.status, s.alerts, s.accepted_at as "acceptedAt", s.revoked_at as "revokedAt"
         from shares s left join users p on p.id = s.owner_id and s.status = 'active'
        where s.follower_id = $1 order by s.accepted_at`, userId),
  },
  {
    // Also sensors staff reserved for this person that nobody has paired yet.
    name: 'sensors',
    columns: ['serial', 'status', 'pairedAt', 'expiresAt', 'endedAt', 'endReason'],
    pages: (db, userId) => all(db,
      `select serial, status, paired_at as "pairedAt", expires_at as "expiresAt", ended_at as "endedAt", end_reason as "endReason"
         from sensors where user_id = $1 or (assigned_user_id = $1 and user_id is null) order by paired_at`, userId),
  },
  {
    // ssn_log without `detail`, which can hold sensor codes.
    name: 'sensorChecks',
    columns: ['sensorSerial', 'time', 'operation', 'ok'],
    pages: (db, userId) => paged(db,
      `select id, serial as "sensorSerial", at as "time", op as "operation", ok
         from ssn_log where user_id = $1 and id > $2 order by id`,
      userId, [0], (r) => [r.id]),
  },
  {
    // Clinics this person works for.
    name: 'clinicMemberships',
    columns: ['clinicName', 'isAdmin'],
    pages: (db, userId) => all(db,
      `select c.name as "clinicName", m.is_admin as "isAdmin"
         from clinic_members m join clinics c on c.id = m.clinic_id where m.user_id = $1 order by c.name`, userId),
  },
  {
    name: 'devices',
    columns: ['platform', 'appVersion', 'createdAt', 'lastSeenAt'],
    pages: (db, userId) => all(db,
      `select platform, app_version as "appVersion", created_at as "createdAt", last_seen_at as "lastSeenAt"
         from devices where user_id = $1 order by created_at`, userId),
  },
  {
    name: 'subscriptions',
    columns: ['platform', 'planId', 'productId', 'status', 'expiresAt', 'autoRenew', 'createdAt', 'updatedAt'],
    pages: (db, userId) => all(db,
      `select platform, plan_id as "planId", product_id as "productId", status, expires_at as "expiresAt", auto_renew as "autoRenew",
              created_at as "createdAt", updated_at as "updatedAt"
         from subscriptions where user_id = $1 order by created_at`, userId),
  },
];

// ---- JSON

const pick = (row, columns) => Object.fromEntries(columns.map((c) => [c, row[c] ?? null]));

async function* jsonChunks(db, userId) {
  let profile = null;
  for await (const rows of PROFILE.pages(db, userId)) profile = pick(rows[0], PROFILE.columns);
  yield Buffer.from(`{"exportedAt":${JSON.stringify(new Date())},"profile":${JSON.stringify(profile)}`);
  for (const table of TABLES) {
    yield Buffer.from(`,\n"${table.name}":[`);
    let separator = '\n';
    for await (const rows of table.pages(db, userId)) {
      yield Buffer.from(separator + rows.map((r) => JSON.stringify(pick(r, table.columns))).join(',\n'));
      separator = ',\n';
    }
    yield Buffer.from(']');
  }
  yield Buffer.from('}\n');
}

// ---- CSV

const isTime = (column) => column === 'time' || column.endsWith('At');

export function csvField(v) {
  if (v == null) return '';
  // Spreadsheets recognise this form as a date; the header says it is UTC.
  if (v instanceof Date) return v.toISOString().slice(0, 19).replace('T', ' ');
  if (typeof v !== 'string') return String(v);
  // A spreadsheet runs text that starts like a formula, and names and labels can come from other people.
  const s = /^[=+\-@\t\r]/.test(v) ? `'${v}` : v;
  return /[",\r\n]/.test(s) ? `"${s.replaceAll('"', '""')}"` : s;
}

async function* csvChunks(table, db, userId) {
  // The byte order mark makes Excel read Arabic and Kurdish text as UTF-8.
  yield Buffer.from(`\uFEFF${table.columns.map((c) => (isTime(c) ? `${c} (UTC)` : c)).join(',')}\r\n`);
  for await (const rows of table.pages(db, userId)) {
    yield Buffer.from(rows.map((r) => `${table.columns.map((c) => csvField(r[c])).join(',')}\r\n`).join(''));
  }
}

const csvFileName = (name) => `${name.replace(/[A-Z]/g, (l) => `_${l.toLowerCase()}`)}.csv`;

function csvZip(db, userId) {
  const zip = new yazl.ZipFile();
  const out = zip.outputStream;
  let current = null;
  // yazl neither reports a failing source nor stops it when the download is cancelled.
  zip.on('error', (err) => out.destroy(err));
  out.on('close', () => current?.destroy());
  for (const table of [PROFILE, ...TABLES]) {
    zip.addReadStreamLazy(csvFileName(table.name), (cb) => {
      if (out.destroyed) return;
      current = Readable.from(csvChunks(table, db, userId));
      current.on('error', (err) => out.destroy(err));
      cb(null, current);
    });
  }
  zip.end();
  return out;
}

// ---- used by the route

export const EXPORT_FORMATS = {
  json: { contentType: 'application/json; charset=utf-8', extension: 'json', stream: (db, userId) => Readable.from(jsonChunks(db, userId)) },
  csv: { contentType: 'application/zip', extension: 'zip', stream: csvZip },
};

/**
 * Writes the audit entry and enforces the limit: DOWNLOADS_PER_HOUR for each format. A download seen to fail doesn't
 * count, up to MAX_ATTEMPTS_PER_HOUR. The audit log is the counter, so the limit survives a restart.
 */
export async function beginExport(db, req, format) {
  await db.tx(async (tx) => {
    // Two requests at the same moment take turns. This lock doesn't block uploads, which reference the user row.
    await tx.query('select 1 from users where id = $1 for no key update', [req.user.id]);
    const n = await tx.one(
      `select count(*) filter (where action = 'user.export')::int as started, count(*) filter (where action = 'user.export_failed')::int as failed
         from audit_log where target_type = 'user' and target_id = $1 and action in ('user.export', 'user.export_failed')
          and meta->>'format' = $2 and at > now() - interval '1 hour'`,
      [req.user.id, format],
    );
    if (n.started - n.failed >= DOWNLOADS_PER_HOUR || n.started >= MAX_ATTEMPTS_PER_HOUR) {
      throw new HttpError(429, 'export_limited', 'too many downloads in the last hour');
    }
    await audit(tx, req, 'user.export', 'user', req.user.id, { format });
  });
}

export const exportFailed = (db, req, format) => audit(db, req, 'user.export_failed', 'user', req.user.id, { format });
