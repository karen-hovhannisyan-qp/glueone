import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';

import { createDemoFeed } from '../src/services/demoFeed.js';
import { withHealthConsent } from '../src/services/consent.js';
import { hashPassword, sha256 } from '../src/security.js';
import { portalLogin, portalUser, series, setup, signup } from './helpers.js';

const MIN = 60_000;
const SERIAL = '5221042001';
const JOURNAL_ID = '0f8fad5b-d9cb-469f-a165-70867728950e';
let env;
const apple = {
  async verifyTransaction() {
    return { originalTransactionId: '9000', productId: 'com.gluone.plus.monthly', expiresAt: new Date(Date.now() + 30 * 86_400_000), status: 'active', autoRenew: true, environment: 'Sandbox', raw: {} };
  },
};
before(async () => { env = await setup({ overrides: { apple } }); });
after(async () => env.close());

const call = (method, url, h, payload) => env.app.inject({ method, url, headers: h, payload });
const withdraw = (h) => call('POST', '/v1/me/consent/withdraw', h);
const give = (h, version = '2026-12') => call('POST', '/v1/me/consent', h, { version, healthData: true });
const upload = (h, readings) => call('POST', '/v1/sync/readings', h, { sensorSerial: SERIAL, readings });
const journal = (h, title = 'Dolma') => {
  const t = Date.now() - 1000;
  return call('POST', '/v1/sync/journal', h, { entries: [{ id: JOURNAL_ID, kind: 'meal', t, title, updatedAt: t }] });
};
const user = (id) => env.db.one('select * from users where id = $1', [id]);
const count = async (table, id) => (await env.db.one(`select count(*)::int as n from ${table} where user_id = $1`, [id])).n;
const logged = async (id) => (await env.db.query("select action, actor_id, meta from audit_log where target_id = $1 and action ~ 'consent|health_data' order by id", [id])).rows;

/** Someone with a session but without the sign-up request, which is limited to 10 a minute. */
async function person(name) {
  const { db } = env;
  const u = await db.one(
    `insert into users (email, name, password_hash, consent_version, consent_at)
     values ($1, $2, $3, '2026-11', now() - interval '1 day') returning id`, [`${name}@example.com`, name, await hashPassword('correct horse battery')]);
  await db.query("insert into sessions (user_id, token_hash, kind, expires_at) values ($1, $2, 'app', now() + interval '1 day')", [u.id, sha256(`token-${name}`)]);
  return { id: u.id, h: { authorization: `Bearer token-${name}` } };
}
const follow = (owner, follower) =>
  env.db.query("insert into shares (owner_id, kind, status, follower_id, accepted_at) values ($1, 'follower', 'active', $2, now())", [owner.id, follower.id]);

test('after a withdrawal uploads are refused, the time is stored and the account keeps working', async () => {
  const { app, db } = env;
  const s = await signup(app, 'zainab@example.com');
  const me = { id: s.user.id, h: s.h };
  assert.equal(s.user.healthConsentWithdrawnAt, null);
  assert.equal((await upload(me.h, series(5, Date.now(), () => 120))).statusCode, 200);
  assert.equal((await journal(me.h)).statusCode, 200);
  await call('PATCH', '/v1/me', me.h, { diabetesType: 'type1', alertSettings: { lowMgdl: 75 } });

  const w = await withdraw(me.h);
  assert.equal(w.statusCode, 200);
  assert.ok(Date.parse(w.json().user.healthConsentWithdrawnAt));
  const at = (await user(me.id)).health_consent_withdrawn_at;
  assert.ok(Math.abs(Date.now() - at.getTime()) < 10_000);
  await withdraw(me.h);
  assert.deepEqual((await user(me.id)).health_consent_withdrawn_at, at, 'a second withdrawal keeps the first time');

  for (const r of [
    await upload(me.h, []), // how a paused phone asks
    await upload(me.h, [{ id: 90, t: Date.now(), mgdl: 50 }]),
    await journal(me.h, 'Changed'),
    await call('PATCH', '/v1/me', me.h, { name: 'Nope', diabetesType: 'type2' }),
    await call('PATCH', '/v1/me', me.h, { alertSettings: { lowMgdl: 80 } }),
  ]) {
    assert.equal(r.statusCode, 403);
    assert.equal(r.json().error, 'consent_withdrawn');
  }
  assert.equal(await count('readings', me.id), 5);
  assert.equal((await db.one('select title from journal where user_id = $1', [me.id])).title, 'Dolma');
  assert.equal(await count('alert_events', me.id), 0);
  const u = await user(me.id);
  assert.deepEqual([u.name, u.diabetes_type, u.alert_settings], ['zainab', 'type1', { lowMgdl: 75 }]);

  // Everything that rests on the contract.
  const login = await call('POST', '/v1/auth/login', {}, { email: 'zainab@example.com', password: 'correct horse battery' });
  assert.equal(login.statusCode, 200);
  assert.ok(login.json().user.healthConsentWithdrawnAt, 'a second phone learns about it when signing in');
  const patch = await call('PATCH', '/v1/me', me.h, { name: 'Zainab', language: 'ar', phone: '+9647701234567' });
  assert.deepEqual([patch.statusCode, patch.json().user.name, patch.json().user.language], [200, 'Zainab', 'ar']);
  const profile = await call('GET', '/v1/me', me.h);
  assert.equal(profile.json().plan.id, 'free');
  assert.equal((await call('POST', '/v1/devices', me.h, { platform: 'android', pushToken: 'push-token-zainab' })).statusCode, 200);
  assert.equal((await call('GET', '/v1/shares', me.h)).statusCode, 200);
  // Own data stays readable and downloadable.
  assert.equal((await call('GET', '/v1/sync/readings', me.h)).json().readings.length, 5);
  const exported = (await call('GET', '/v1/me/export', me.h)).json();
  assert.equal(exported.profile.healthConsentWithdrawnAt, at.toISOString());
  assert.equal(exported.readings.length, 5);
});

test('giving consent again stores the new version and time, and sync works', async () => {
  const me = await person('again');
  const before = await user(me.id);
  await withdraw(me.h);
  assert.equal((await upload(me.h, series(2, Date.now(), () => 110))).statusCode, 403);

  assert.equal((await call('POST', '/v1/me/consent', me.h, { version: '2026-12', healthData: false })).statusCode, 400);
  assert.equal((await call('POST', '/v1/me/consent', me.h, { healthData: true })).statusCode, 400);
  assert.ok((await user(me.id)).health_consent_withdrawn_at);

  const r = await give(me.h);
  assert.equal(r.statusCode, 200);
  assert.equal(r.json().user.healthConsentWithdrawnAt, null);
  const u = await user(me.id);
  assert.equal(u.consent_version, '2026-12');
  assert.ok(u.consent_at > before.consent_at);
  assert.equal((await upload(me.h, series(2, Date.now(), () => 110))).json().stored, 2);
  assert.equal((await journal(me.h)).json().stored, 1);
  assert.equal((await call('PATCH', '/v1/me', me.h, { diabetesType: 'type1' })).json().user.diabetesType, 'type1');

  assert.deepEqual((await logged(me.id)).map((x) => [x.action, x.actor_id, x.meta]),
    [['consent.withdraw', me.id, null], ['consent.give', me.id, { version: '2026-12' }]]);
});

test('a withdrawal waits for an upload in progress, and a later one stores nothing', async () => {
  const { db } = env;
  const me = await person('race');
  let finish;
  const holding = new Promise((r) => { finish = r; });
  let started;
  const running = new Promise((r) => { started = r; });
  const slow = withHealthConsent(db, me.id, async (tx) => {
    await tx.query("insert into readings (user_id, sensor_serial, glucose_id, t, mgdl) values ($1, $2, 1, now(), 100)", [me.id, SERIAL]);
    started();
    await holding;
  });
  await running;
  let done = false;
  const w = withdraw(me.h).then((r) => { done = true; return r; });
  await new Promise((r) => { setTimeout(r, 200); });
  assert.equal(done, false, 'not confirmed while health data is still being written');
  finish();
  await slow;
  assert.equal((await w).statusCode, 200);
  assert.equal((await upload(me.h, [{ id: 2, t: Date.now(), mgdl: 100 }])).statusCode, 403);
  assert.equal(await count('readings', me.id), 1);

  // Two profile changes at once must not lock each other.
  await give(me.h);
  const both = await Promise.all(Array.from({ length: 6 }, (_, i) => call('PATCH', '/v1/me', me.h, { alertSettings: { lowMgdl: 70 + i } })));
  assert.deepEqual(both.map((r) => r.statusCode), Array(6).fill(200));
});

test('followers get no pushes and see no data until consent is given again', async () => {
  const { services, pushed, clock } = env;
  const patient = await person('patient');
  const mum = await person('mum');
  await follow(patient, mum);
  const now = Date.now();
  clock.now = now;
  await call('PATCH', '/v1/me', patient.h, { alertSettings: { lowMgdl: 80, highMgdl: 200 } });
  await upload(patient.h, series(5, now, () => 110));
  const seen = () => call('GET', '/v1/following', mum.h).then((r) => r.json().following[0]);
  const { shareId, ...active } = await seen();
  assert.deepEqual(active, { ownerId: patient.id, name: 'patient', alerts: true, paused: false, lowMgdl: 80, highMgdl: 200, latest: { t: now, mgdl: 110, trend: 0 } });

  await withdraw(patient.h);
  pushed.length = 0;
  assert.equal((await upload(patient.h, [{ id: 50, t: now, mgdl: 45 }])).statusCode, 403);
  // A low that was stored just before the withdrawal.
  await env.db.query("insert into readings (user_id, sensor_serial, glucose_id, t, mgdl) values ($1, $2, 60, to_timestamp($3 / 1000.0), 45)", [patient.id, SERIAL, now + 1]);
  assert.equal(await services.alerts.onUpload(patient.id), null);
  clock.now = now + 40 * MIN;
  assert.equal(await services.alerts.checkSignalLoss(), 0, 'no "no new readings" for a pause the patient chose');
  assert.equal(pushed.length, 0);
  assert.equal(await count('alert_events', patient.id), 0);

  assert.deepEqual(await seen(), { shareId, ownerId: patient.id, name: 'patient', alerts: true, paused: true, lowMgdl: 70, highMgdl: null, latest: null });
  const chart = () => call('GET', `/v1/following/${patient.id}/readings?from=${now - 60 * MIN}&to=${now + 60 * MIN}`, mum.h);
  assert.deepEqual([(await chart()).statusCode, (await chart()).json().error], [403, 'consent_withdrawn']);

  // Consent given again: old readings are visible at once, and the phone gets time to send new ones.
  await give(patient.h);
  await env.db.query("update users set consent_at = to_timestamp($2 / 1000.0) where id = $1", [patient.id, clock.now]);
  assert.equal((await seen()).paused, false);
  assert.equal((await chart()).statusCode, 200);
  assert.equal(await services.alerts.checkSignalLoss(), 0, 'not right after consent');
  clock.now += 31 * MIN;
  assert.equal(await services.alerts.checkSignalLoss(), 1, 'but the family hears about it if nothing arrives');
  await upload(patient.h, [{ id: 70, t: clock.now, mgdl: 50 }]);
  assert.deepEqual(pushed.map((p) => [p.userId, p.data.kind]), [[mum.id, 'no_data'], [mum.id, 'urgent_low']]);
});

test('after a long pause the family hears if a running sensor does not send again', async () => {
  const { services, pushed, clock, db } = env;
  const HOUR = 60 * MIN;
  const running = await person('long.running'), wiped = await person('long.wiped'), none = await person('long.none'), fresh = await person('long.fresh');
  const mum = await person('long.mum');
  const now = Date.now();
  const at = (ms) => new Date(now + ms);
  let n = 0;
  for (const p of [running, wiped, none, fresh]) {
    await follow(p, mum);
    if (p !== wiped) await db.query("insert into readings (user_id, sensor_serial, glucose_id, t, mgdl) values ($1, $2, 1, $3, 100)", [p.id, SERIAL, at(-48 * HOUR)]);
    if (p !== none) await db.query("insert into sensors (serial, status, user_id, paired_at, expires_at) values ($1, 'paired', $2, $3, $4)", [`522104210${n++}`, p.id, at(p === fresh ? 0 : -72 * HOUR), at(48 * HOUR)]);
    await withdraw(p.h);
    await give(p.h);
  }
  pushed.length = 0;
  clock.now = now + 20 * MIN;
  assert.equal(await services.alerts.checkSignalLoss(), 0, 'not right after consent');
  clock.now = now + 40 * MIN;
  assert.equal(await services.alerts.checkSignalLoss(), 2);
  assert.deepEqual(pushed.map((p) => p.data.ownerId).sort(), [running.id, wiped.id].sort(), 'not without a sensor or during its warm-up');
  assert.match(pushed[0].body, /\b(39|40) minutes/);
  await db.query('update alert_events set at = to_timestamp($1 / 1000.0) where user_id = any($2::uuid[])', [clock.now, [running.id, wiped.id]]);
  assert.equal(await services.alerts.checkSignalLoss(), 0, 'once');
});

test('giving consent again does not repeat "no new readings" for a sensor that has ended', async () => {
  const { services, pushed, clock, db } = env;
  const ended = await person('ended'), running = await person('ended.not');
  const now = Date.now();
  for (const p of [ended, running]) {
    await follow(p, await person(`mum.of.${p.id}`));
    await upload(p.h, series(1, now, () => 100));
  }
  await db.query("insert into sensors (serial, status, user_id, paired_at, expires_at) values ('5221042110', 'paired', $1, now() - interval '3 days', now() + interval '3 days')", [running.id]);
  clock.now = now + 31 * MIN;
  pushed.length = 0;
  const told = () => pushed.map((x) => x.data.ownerId).filter((id) => [ended.id, running.id].includes(id)); // not those of other tests
  await services.alerts.checkSignalLoss();
  assert.deepEqual(told().sort(), [ended.id, running.id].sort());
  await db.query('update alert_events set at = to_timestamp($1 / 1000.0) where user_id = any($2::uuid[])', [clock.now, [ended.id, running.id]]);
  for (const p of [ended, running]) {
    await withdraw(p.h);
    await give(p.h);
    await db.query('update users set consent_at = to_timestamp($2 / 1000.0) where id = $1', [p.id, now + 90 * MIN]);
  }
  pushed.length = 0;
  clock.now = now + 125 * MIN;
  await services.alerts.checkSignalLoss();
  assert.deepEqual(told(), [running.id]);
});

test('withdrawing while pushes are being sent stores no alert', async () => {
  const { services, clock } = env;
  const patient = await person('midway');
  await follow(patient, await person('midway.mum'));
  clock.now = Date.now();
  const original = services.push.sendToUser;
  await env.db.query("insert into readings (user_id, sensor_serial, glucose_id, t, mgdl) values ($1, $2, 1, now(), 45)", [patient.id, SERIAL]);
  services.push.sendToUser = async () => { await withdraw(patient.h); return 1; };
  try {
    await services.alerts.onUpload(patient.id);
  } finally {
    services.push.sendToUser = original;
  }
  assert.equal(await count('alert_events', patient.id), 0);
});

test('a doctor sees that consent was withdrawn, and no health data; staff see only the date', async () => {
  const { app, db } = env;
  const clinic = await db.one("insert into clinics (name) values ('Consent Clinic') returning id");
  const { user: doc, secret } = await portalUser(db, { email: 'dr.consent@clinic.test', role: 'clinician' });
  await db.query('insert into clinic_members (clinic_id, user_id) values ($1, $2)', [clinic.id, doc.id]);
  const d = await portalLogin(app, 'dr.consent@clinic.test', secret);
  const p = await person('noor');
  await db.query("insert into shares (owner_id, kind, status, clinic_id, accepted_at) values ($1, 'clinic', 'active', $2, now())", [p.id, clinic.id]);
  await db.query("insert into sensors (serial, status, user_id, paired_at, expires_at) values ('5221042009', 'paired', $1, now(), now() + interval '15 days')", [p.id]);
  await call('PATCH', '/v1/me', p.h, { diabetesType: 'type1' });
  await upload(p.h, series(20, Date.now(), () => 120));
  const row = async () => (await call('GET', '/v1/portal/patients', d.h)).json().patients[0];
  const open = async () => Promise.all(['summary', 'readings'].map((x) => call('GET', `/v1/portal/patients/${p.id}/${x}`, d.h)));
  const normal = await row();
  assert.ok(normal.latest && normal.days14 && normal.sensorExpires && normal.diabetesType === 'type1' && normal.consentWithdrawn === false);

  await withdraw(p.h);
  const paused = await row();
  assert.deepEqual([paused.name, paused.consentWithdrawn, paused.latest, paused.days14, paused.sensorExpires, paused.diabetesType], ['noor', true, null, null, null, null]);
  for (const r of await open()) assert.deepEqual([r.statusCode, r.json().error], [403, 'consent_withdrawn']);

  const sup = await portalUser(db, { email: 'support.consent@gluone.test', role: 'support' });
  const s = await portalLogin(app, 'support.consent@gluone.test', sup.secret);
  const seen = (await call('GET', `/v1/portal/users/${p.id}`, s.h)).json().user;
  assert.ok(seen.healthConsentWithdrawnAt);
  assert.deepEqual([seen.diabetesType, seen.alertSettings], [null, {}]);
  const patched = (await call('PATCH', `/v1/portal/users/${p.id}`, s.h, { disabled: false })).json().user;
  assert.deepEqual([patched.diabetesType, patched.alertSettings], [null, {}]);

  await give(p.h);
  assert.equal((await row()).days14.readings, 20);
  for (const r of await open()) assert.equal(r.statusCode, 200);

  // The doctor can still unlink a patient who has withdrawn.
  await withdraw(p.h);
  assert.equal((await call('DELETE', `/v1/portal/patients/${p.id}`, d.h, {})).statusCode, 200);
});

test('health data is deleted as a separate step, with the password and only after a withdrawal', async () => {
  const { db } = env;
  const me = await person('wipe');
  const other = await person('wipe.other');
  for (const u of [me, other]) {
    await upload(u.h, series(4, Date.now(), () => 100));
    await journal(u.h);
    await call('PATCH', '/v1/me', u.h, { diabetesType: 'type1', alertSettings: { lowMgdl: 75 } });
    await db.query("insert into alert_events (user_id, kind, mgdl) values ($1, 'low', 60)", [u.id]);
  }
  await follow(me, other);
  const wipe = (password) => call('DELETE', '/v1/me/health-data', me.h, { password });
  const rows = async (u) => [await count('readings', u.id), await count('journal', u.id), await count('alert_events', u.id)];

  const early = await wipe('correct horse battery');
  assert.deepEqual([early.statusCode, early.json().error], [409, 'consent_active']);
  await withdraw(me.h);
  assert.deepEqual(await rows(me), [4, 1, 1], 'a withdrawal alone deletes nothing');
  const wrong = await wipe('wrong password');
  assert.deepEqual([wrong.statusCode, wrong.json().error], [401, 'invalid_credentials']);
  assert.deepEqual(await rows(me), [4, 1, 1]);

  const ok = await wipe('correct horse battery');
  assert.equal(ok.statusCode, 200);
  assert.deepEqual([ok.json().user.diabetesType, ok.json().user.alertSettings, ok.json().user.name], [null, {}, 'wipe']);
  assert.ok(ok.json().user.healthConsentWithdrawnAt, 'consent stays withdrawn');
  assert.deepEqual(await rows(me), [0, 0, 0]);
  assert.deepEqual(await rows(other), [4, 1, 1]);
  assert.equal((await user(other.id)).diabetes_type, 'type1');
  assert.equal((await call('GET', '/v1/shares', me.h)).json().shares.length, 1, 'sharing links stay');
  assert.deepEqual((await logged(me.id)).map((x) => x.action), ['consent.withdraw', 'health_data.delete']);
});

test('deleted health data does not come back from a phone after consent is given again', async () => {
  const me = await person('back');
  const now = Date.now();
  const old = now - 60 * MIN, id = (n) => JOURNAL_ID.replace(/.$/, n);
  const entry = (n, updatedAt) => ({ id: id(n), kind: 'meal', t: old, title: `m${n}`, updatedAt });
  const all = { entries: [entry(1, old), entry(2, now + 5 * MIN)] }; // the second one logged or changed after the withdrawal
  const sensor = [{ id: 1, t: old, mgdl: 100 }, { id: 2, t: now + 5 * MIN, mgdl: 110 }];
  await upload(me.h, sensor.slice(0, 1));
  await call('POST', '/v1/sync/journal', me.h, { entries: all.entries.slice(0, 1) });
  await withdraw(me.h);
  assert.equal((await call('DELETE', '/v1/me/health-data', me.h, { password: 'correct horse battery' })).statusCode, 200);
  await give(me.h);

  assert.deepEqual((await upload(me.h, sensor)).json(), { stored: 1, lastId: 2 }, 'accepted, so that the phone moves on');
  assert.equal((await call('POST', '/v1/sync/journal', me.h, all)).json().stored, 1);
  const { readings, journal: entries, profile } = (await call('GET', '/v1/me/export', me.h)).json();
  assert.equal(readings.length, 1);
  assert.deepEqual(entries.map((e) => e.title), ['m2']);
  assert.ok(Date.parse(profile.healthDataDeletedBefore));

  // Without a deletion nothing is held back.
  const kept = await person('back.kept');
  await withdraw(kept.h);
  await give(kept.h);
  assert.equal((await upload(kept.h, sensor)).json().stored, 2);
});

test('wrong passwords for the deletion lock the account, as at sign-in', async () => {
  const { db } = env;
  const me = await person('guess');
  await withdraw(me.h);
  await db.query('update users set failed_logins = 8 where id = $1', [me.id]);
  const wipe = (password) => call('DELETE', '/v1/me/health-data', me.h, { password });
  assert.equal((await wipe('nope')).statusCode, 401);
  assert.equal((await wipe('nope')).statusCode, 401);
  const locked = await wipe('correct horse battery');
  assert.deepEqual([locked.statusCode, locked.json().error], [423, 'account_locked']);
  await db.query("update users set locked_until = now() - interval '1 second' where id = $1", [me.id]);
  assert.equal((await wipe('correct horse battery')).statusCode, 200);
  assert.equal((await user(me.id)).failed_logins, 0);
});

test('sensors, SSN verification and billing work while consent is withdrawn', async () => {
  const me = await person('sensor');
  await withdraw(me.h);
  const serial = '5221042010';
  const ssn = '23C3147590030124000J3';
  const keys = { name: `Anytime${serial}`, address: 'C1:22:33:44:55:66', bindTimeMs: 1762400000000, randomB: [1, 2, 3, 4], kCipher: 77, authId: '4821', ssn, k: 1.5, r: 0.2, initNumber: 15, endNumber: 7695 };
  for (const [method, url, payload] of [
    ['POST', '/v1/sensors/activate', { serial }],
    ['POST', `/v1/sensors/${serial}/paired`, { pairedAtMs: Date.now(), ssn }],
    ['PUT', `/v1/sensors/${serial}/keys`, { keys }],
    ['GET', '/v1/sensors/keys'],
    ['POST', '/v1/ssn/check', { ssn, sn: `Anytime${serial}` }],
    ['POST', '/v1/ssn/report', { oldKrCode: ssn, newKrCode: ssn, updateResult: true, serial }],
    ['POST', `/v1/sensors/${serial}/ended`, { reason: 'expired' }],
  ]) {
    const r = await call(method, url, me.h, payload);
    assert.equal(r.statusCode, 200, `${url}: ${r.body}`);
  }
  const bought = await call('POST', '/v1/purchases/apple', me.h, { transactionId: '1000' });
  assert.equal(bought.statusCode, 200, bought.body);
  assert.equal((await call('GET', '/v1/me', me.h)).json().plan.id, 'plus');
});

test('the demo feed skips people who withdrew consent', async () => {
  const { db } = env;
  const me = await person('feed');
  const feed = createDemoFeed({ db, alerts: { async onUpload() {} }, config: { demoFeedEmails: ['feed@example.com'] }, log: { warn() {} } });
  await withdraw(me.h);
  assert.equal(await feed.tick(), 0);
  await give(me.h);
  assert.ok(await feed.tick() > 0);
});
