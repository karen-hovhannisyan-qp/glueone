import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { inflateRawSync } from 'node:zlib';

import { csvField } from '../src/services/export.js';
import { series, setup, signup } from './helpers.js';

const DAY = 86_400_000;
let env;
before(async () => { env = await setup(); });
after(async () => env.close());

const download = (h, format) => env.app.inject({ method: 'GET', url: `/v1/me/export${format ? `?format=${format}` : ''}`, headers: h });
/** A real connection, for what `inject` can't show: cancelled and broken downloads. */
const listen = async () => (env.app.server.listening ? `http://127.0.0.1:${env.app.server.address().port}` : env.app.listen({ port: 0, host: '127.0.0.1' }));
const entries = async (userId, action) =>
  (await env.db.query('select * from audit_log where target_id = $1 and action = $2 order by id', [userId, action])).rows;

/** Reads a zip through its central directory, as spreadsheet programs do. Returns { name: text }. */
function unzip(buf) {
  const end = buf.lastIndexOf(Buffer.from('PK\x05\x06', 'latin1'));
  assert.ok(end > 0, 'has a zip directory');
  const files = {};
  let p = buf.readUInt32LE(end + 16);
  for (let i = 0; i < buf.readUInt16LE(end + 10); i++) {
    const [size, nameLen, extraLen, commentLen] = [buf.readUInt32LE(p + 20), buf.readUInt16LE(p + 28), buf.readUInt16LE(p + 30), buf.readUInt16LE(p + 32)];
    const local = buf.readUInt32LE(p + 42);
    const start = local + 30 + buf.readUInt16LE(local + 26) + buf.readUInt16LE(local + 28);
    files[buf.toString('utf8', p + 46, p + 46 + nameLen)] = inflateRawSync(buf.subarray(start, start + size)).toString('utf8');
    p += 46 + nameLen + extraLen + commentLen;
  }
  return files;
}

async function addReadings(userId, serial, rs) {
  await env.db.query(
    `insert into readings (user_id, sensor_serial, glucose_id, t, mgdl)
     select $1, $2, * from unnest($3::int[], $4::timestamptz[], $5::smallint[])`,
    [userId, serial, rs.map((r) => r.id), rs.map((r) => new Date(r.t)), rs.map((r) => r.mgdl)],
  );
}

/** Someone else in the database (sign-up over the API is limited to 10 a minute). */
const person = (email, name) => env.db.one("insert into users (email, name, password_hash) values ($1, $2, 'x') returning id", [email, name]);

/** A Free user with one row in every table, a secret in every secret column, and other people around them. */
async function fullUser(name) {
  const { db } = env;
  const me = await signup(env.app, `${name}@example.com`, { name: 'زينب, "Z"' });
  const mum = await person(`${name}.mum@example.com`, '=HYPERLINK("http://evil")');
  const ex = await person(`${name}.ex@example.com`, 'EXFOLLOWERNAME');
  const patient = await person(`${name}.patient@example.com`, 'Followed Patient');
  const id = me.user.id;
  await db.query("update users set phone = '+9647701234567', diabetes_type = 'type1', totp_secret = 'SECRETTOTP', alert_settings = '{\"lowMgdl\": 72, \"highMgdl\": 240}' where id = $1", [id]);
  const now = Date.now();
  // More than one page on one sensor, all older than the Free plan's 90 days, and a second sensor with recent ones.
  await addReadings(id, '5000000001', series(5001, now - 100 * DAY, (i) => 100 + (i % 50)));
  await addReadings(id, '5000000002', series(10, now, () => 111));
  await addReadings(patient.id, '5000000003', series(3, now, () => 399));
  await db.query("update readings set trend = -2, error_code = 7 where user_id = $1 and sensor_serial = '5000000002' and glucose_id = 9", [id]);
  await db.query(
    `insert into journal (id, user_id, kind, t, title, meal_type, carbs, minutes, note, deleted) values
      (gen_random_uuid(), $1, 'meal', now() - interval '2 hours', 'نان و پەنیر', 1, 45, null, E'line one\nline two', false),
      (gen_random_uuid(), $1, 'activity', now() - interval '1 hour', '', null, null, 25, null, true)`, [id]);
  await db.query("insert into alert_events (user_id, kind, mgdl) values ($1, 'low', 61)", [id]);
  const clinic = await db.one("insert into clinics (name, phone) values ('Export Clinic', 'CLINICPHONE') returning id");
  await db.query(
    `insert into shares (owner_id, kind, status, label, follower_id, clinic_id, invite_code, accepted_at, revoked_at) values
      ($1, 'follower', 'active', 'Mum', $2, null, null, now(), null),
      ($1, 'follower', 'revoked', 'Old friend', $3, null, null, now(), now()),
      ($1, 'follower', 'pending', 'New', null, null, $6, null, null),
      ($1, 'clinic', 'active', null, null, $4, null, now(), null),
      ($5, 'follower', 'active', 'SECRETLABEL', $1, null, null, now(), null)`,
    [id, mum.id, ex.id, clinic.id, patient.id, `SECRETINVITE${name}`]);
  const sensor = await db.one(
    `insert into sensors (serial, status, user_id, ssn, notes, paired_at, expires_at) values ($1, 'paired', $2, 'SECRETSSN', 'STAFFNOTE', now(), now() + interval '15 days') returning id`,
    [name === 'json' ? '5000000002' : '5000000012', id]);
  await db.query("insert into sensor_keys (sensor_id, user_id, blob) values ($1, $2, 'SECRETKEYBLOB')", [sensor.id, id]);
  // Reserved for this person; and one reserved for them that somebody else has paired, which stays private.
  const n = name === 'json' ? '1' : '2';
  await db.query("insert into sensors (serial, status, assigned_user_id) values ($1, 'assigned', $2)", [`500000010${n}`, id]);
  await db.query("insert into sensors (serial, status, assigned_user_id, user_id, paired_at) values ($1, 'paired', $2, $3, now())", [`500000990${n}`, id, patient.id]);
  await db.query(
    `insert into ssn_log (user_id, serial, op, ok, detail) values
      ($1, '5000000002', 'check', true, '{"krCode": "SECRETKRCODE"}'), ($2, '5000009909', 'check', false, null)`, [id, patient.id]);
  await db.query('insert into clinic_members (clinic_id, user_id, is_admin) values ($1, $2, true)', [clinic.id, id]);
  await db.query("insert into devices (user_id, platform, push_token, app_version) values ($1, 'android', $2, '1.0.0')", [id, `SECRETPUSH${name}`]);
  await db.query("insert into subscriptions (user_id, platform, plan_id, external_id, status, raw) values ($1, 'google', 'plus', $2, 'expired', '{\"x\": \"SECRETRAW\"}')", [id, `SECRETSTORE${name}`]);
  return me;
}

/** Nothing secret and nothing of other people beyond what an active share shows. */
async function assertClean(text, me) {
  const u = await env.db.one('select password_hash from users where id = $1', [me.user.id]);
  const token = me.h.authorization.slice(7);
  for (const s of ['SECRET', 'STAFFNOTE', 'CLINICPHONE', 'EXFOLLOWERNAME', '.ex@', '.patient@', '399', '50000099', u.password_hash, token]) {
    assert.ok(!text.includes(s), `export contains ${s}`);
  }
}

test('JSON: a Free user gets every reading and every table, without secrets or other people\'s data', async () => {
  const me = await fullUser('json');
  const r = await download(me.h);
  assert.equal(r.statusCode, 200);
  assert.match(r.headers['content-type'], /^application\/json/);
  assert.match(r.headers['content-disposition'], /^attachment; filename="glu-one-data-\d{4}-\d\d-\d\d\.json"$/);
  assert.equal(r.headers['cache-control'], 'no-store');
  const j = r.json();

  assert.equal(j.readings.length, 5011);
  assert.equal(new Set(j.readings.map((x) => `${x.sensorSerial} ${x.time}`)).size, 5011);
  assert.equal(j.readings.filter((x) => Date.now() - Date.parse(x.time) > 90 * DAY).length, 5001);
  const last = j.readings.at(-1);
  assert.deepEqual({ ...last, time: null }, { sensorSerial: '5000000002', time: null, mgdl: 111, trend: -2, errorCode: 7 });

  const { email, name, phone, language, diabetesType, alertLowMgdl, alertHighMgdl, consentVersion, consentAt } = j.profile;
  assert.deepEqual({ email, name, phone, language, diabetesType, alertLowMgdl, alertHighMgdl, consentVersion },
    { email: 'json@example.com', name: 'زينب, "Z"', phone: '+9647701234567', language: 'en', diabetesType: 'type1', alertLowMgdl: 72, alertHighMgdl: 240, consentVersion: '2026-11' });
  assert.ok(Date.parse(consentAt));

  assert.deepEqual(j.journal.map((x) => [x.kind, x.title, x.carbs, x.minutes, x.note, x.deleted]),
    [['meal', 'نان و پەنیر', 45, null, 'line one\nline two', false], ['activity', '', null, 25, null, true]]);
  assert.deepEqual(j.alertEvents.map((x) => [x.kind, x.mgdl, !!Date.parse(x.time)]), [['low', 61, true]]);
  const shares = Object.fromEntries(j.shares.map((x) => [x.label ?? x.kind, x]));
  assert.equal(shares.Mum.followerEmail, 'json.mum@example.com');
  assert.equal(shares['Old friend'].followerName, null);
  assert.ok(shares['Old friend'].revokedAt);
  assert.equal(shares.New.status, 'pending');
  assert.equal(shares.clinic.clinicName, 'Export Clinic');
  assert.deepEqual(j.following.map((x) => [x.patientName, x.status]), [['Followed Patient', 'active']]);
  assert.deepEqual(j.sensors.map((x) => [x.serial, x.status, !!x.pairedAt, !!x.expiresAt]), [['5000000002', 'paired', true, true], ['5000000101', 'assigned', false, false]]);
  assert.deepEqual(j.sensorChecks.map((x) => [x.sensorSerial, x.operation, x.ok, !!Date.parse(x.time)]), [['5000000002', 'check', true, true]]);
  assert.deepEqual(j.clinicMemberships, [{ clinicName: 'Export Clinic', isAdmin: true }]);
  assert.deepEqual(j.devices.map((x) => [x.platform, x.appVersion]), [['android', '1.0.0']]);
  assert.deepEqual(j.subscriptions.map((x) => [x.platform, x.planId, x.status]), [['google', 'plus', 'expired']]);
  await assertClean(r.body, me);
});

test('CSV: a zip with one file per table that a spreadsheet can open', async () => {
  const me = await fullUser('csv');
  const r = await download(me.h, 'csv');
  assert.equal(r.statusCode, 200);
  assert.equal(r.headers['content-type'], 'application/zip');
  const files = unzip(r.rawPayload);
  assert.deepEqual(Object.keys(files), ['profile.csv', 'readings.csv', 'journal.csv', 'alert_events.csv', 'shares.csv', 'following.csv', 'sensors.csv', 'sensor_checks.csv', 'clinic_memberships.csv', 'devices.csv', 'subscriptions.csv']);
  for (const text of Object.values(files)) assert.ok(text.startsWith('\uFEFF'), 'marked as UTF-8 for Excel');

  const lines = files['readings.csv'].slice(1).trimEnd().split('\r\n');
  assert.equal(lines[0], 'sensorSerial,time (UTC),mgdl,trend,errorCode');
  assert.equal(lines.length, 1 + 5011);
  assert.match(lines[1], /^5000000001,\d{4}-\d\d-\d\d \d\d:\d\d:\d\d,100,0,0$/);
  assert.match(lines.at(-1), /,111,-2,7$/);
  assert.ok(files['profile.csv'].includes('"زينب, ""Z"""'));
  assert.ok(files['journal.csv'].includes('نان و پەنیر,1,45,,"line one\nline two",false,'));
  assert.ok(files['shares.csv'].includes('"\'=HYPERLINK(""http://evil"")"'), 'a formula in a name is only text');
  await assertClean(Object.values(files).join('\n'), me);
});

test('CSV fields: formulas are neutralised, negative numbers stay numbers', () => {
  for (const s of ['=1+1', '+1', '-1', '@x', '\tx']) assert.ok(csvField(s).replace(/^"/, '').startsWith("'"), s);
  assert.equal(csvField(-2), '-2');
  assert.equal(csvField(null), '');
  assert.equal(csvField(false), 'false');
  assert.equal(csvField(new Date('2026-12-28T10:00:00.123Z')), '2026-12-28 10:00:00');
});

test('three per hour and format, also for simultaneous requests, and written to the audit log', async () => {
  const me = await signup(env.app, 'limit@example.com');
  const four = await Promise.all(Array.from({ length: 4 }, () => download(me.h, 'json')));
  assert.deepEqual(four.map((r) => r.statusCode).sort(), [200, 200, 200, 429]);
  assert.equal(four.find((r) => r.statusCode === 429).json().error, 'export_limited');
  assert.equal((await download(me.h, 'csv')).statusCode, 200, 'the other format has its own limit');

  const log = await entries(me.user.id, 'user.export');
  assert.deepEqual(log.map((e) => [e.actor_id, e.actor_role, e.meta.format]), [...Array(3).fill([me.user.id, 'user', 'json']), [me.user.id, 'user', 'csv']]);
  assert.equal((await entries(me.user.id, 'user.export_failed')).length, 0);

  const other = await signup(env.app, 'limit.other@example.com');
  assert.equal((await download(other.h)).statusCode, 200, 'the limit is per person');
  await env.db.query("update audit_log set at = at - interval '61 minutes' where target_id = $1", [me.user.id]);
  assert.equal((await download(me.h)).statusCode, 200);
});

test('needs a session and a known format, and HEAD does not use up the download', async () => {
  const me = await signup(env.app, 'edge@example.com');
  assert.equal((await download({})).statusCode, 401);
  assert.equal((await download(me.h, 'xml')).statusCode, 400);
  assert.equal((await env.app.inject({ method: 'HEAD', url: '/v1/me/export', headers: me.h })).statusCode, 404);
  assert.equal((await download(me.h)).statusCode, 200, 'an account without any data');
});

test('a server error before the first byte does not use up a download', async () => {
  const { app, db } = env;
  const me = await signup(app, 'early.error@example.com');
  const realQuery = db.query;
  db.query = (sql, params) => (/alertLowMgdl/.test(sql) ? Promise.reject(new Error('database went away')) : realQuery(sql, params));
  try {
    assert.equal((await fetch(`${await listen()}/v1/me/export`, { headers: me.h })).status, 500);
    for (let i = 0; i < 50 && !(await entries(me.user.id, 'user.export_failed')).length; i++) await new Promise((ok) => setTimeout(ok, 20));
  } finally {
    db.query = realQuery;
  }
  assert.equal((await entries(me.user.id, 'user.export_failed')).length, 1);
  for (const status of [200, 200, 200, 429]) assert.equal((await download(me.h)).statusCode, status);
});

test('a phone that disconnects before the first byte does not lose its download', async () => {
  const { app, db } = env;
  const me = await signup(app, 'early@example.com');
  const base = await listen();
  const realTx = db.tx;
  db.tx = async (fn) => { const r = await realTx(fn); await new Promise((ok) => setTimeout(ok, 150)); return r; };
  try {
    await assert.rejects(fetch(`${base}/v1/me/export`, { headers: me.h, signal: AbortSignal.timeout(75) }));
    for (let i = 0; i < 50 && !(await entries(me.user.id, 'user.export_failed')).length; i++) await new Promise((ok) => setTimeout(ok, 20));
  } finally {
    db.tx = realTx;
  }
  assert.equal((await entries(me.user.id, 'user.export')).length, 1);
  assert.equal((await entries(me.user.id, 'user.export_failed')).length, 1);
  assert.equal((await download(me.h)).statusCode, 200);
});

test('a cancelled or failed download stops reading, is logged and can be repeated, but not without end', async () => {
  const { app, db } = env;
  const me = await signup(app, 'cancel@example.com');
  await db.query(
    `insert into readings (user_id, sensor_serial, glucose_id, t, mgdl)
     select $1, (6000000000 + s)::text, i, now() - s * interval '42 days' - i * interval '3 minutes', 120
       from generate_series(0, 7) s, generate_series(0, 19999) i`, [me.user.id]);
  const base = await listen();
  const get = (format, signal) => fetch(`${base}/v1/me/export?format=${format}`, { headers: me.h, signal });
  const until = async (n) => {
    for (let i = 0; i < 100 && (await entries(me.user.id, 'user.export_failed')).length < n; i++) await new Promise((r) => setTimeout(r, 20));
    assert.equal((await entries(me.user.id, 'user.export_failed')).length, n);
  };
  const realQuery = db.query;
  let pages = 0;
  let failAt = Infinity;
  db.query = (sql, params) => {
    if (/from readings/.test(sql) && ++pages >= failAt) return Promise.reject(new Error('database went away'));
    return realQuery(sql, params);
  };
  try {
    let failed = 0;
    for (const format of ['json', 'csv']) {
      pages = 0;
      const stop = new AbortController();
      const r = await get(format, stop.signal);
      const reader = r.body.getReader();
      await reader.read();
      stop.abort();
      await reader.read().catch(() => {});
      await until(++failed);
      const seen = pages;
      await new Promise((ok) => setTimeout(ok, 200));
      assert.ok(pages <= seen + 1 && pages < 60, `${format}: reading went on after the download was cancelled (${pages} pages)`);

      // An error in the middle must break the connection: a short file must not look complete.
      pages = 0;
      failAt = 3;
      await assert.rejects(async () => (await get(format)).arrayBuffer(), `${format}: a broken export looked complete`);
      failAt = Infinity;
      await until(++failed);
    }
    assert.equal((await (await get('json')).json()).readings.length, 160_000);

    for (let i = 0; i < 3; i++) {
      failAt = 1;
      pages = 0;
      await assert.rejects(async () => { const r = await get('csv'); assert.equal(r.status, 200); await r.arrayBuffer(); }, /terminated|fetch failed/);
      await until(++failed);
    }
    failAt = Infinity;
    assert.equal((await get('csv')).status, 429, 'five attempts per hour at most');
  } finally {
    db.query = realQuery;
  }
});
