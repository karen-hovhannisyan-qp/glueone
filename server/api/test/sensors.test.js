import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';

import { setup, signup } from './helpers.js';

let env;
before(async () => { env = await setup(); });
after(async () => env.close());

const KEYS = { name: 'Anytime5221041972', address: 'C1:22:33:44:55:66', bindTimeMs: 1762400000000, randomB: [1, 2, 3, 4], kCipher: 77, authId: '4821', ssn: '23C3147590030124000J3', k: 1.5, r: 0.2, initNumber: 15, endNumber: 7695 };

test('activation, pairing and key backup survive a phone change', async () => {
  const { app, db } = env;
  const a = await signup(app, 'a@example.com');
  const act = await app.inject({ method: 'POST', url: '/v1/sensors/activate', headers: a.h, payload: { serial: '5221041972' } });
  assert.equal(act.statusCode, 200);
  const paired = await app.inject({ method: 'POST', url: '/v1/sensors/5221041972/paired', headers: a.h, payload: { pairedAtMs: Date.now(), expiresAtMs: Date.now() + 16 * 86400000, ssn: KEYS.ssn } });
  assert.equal(paired.statusCode, 200);

  const put = await app.inject({ method: 'PUT', url: '/v1/sensors/5221041972/keys', headers: a.h, payload: { keys: KEYS } });
  assert.equal(put.statusCode, 200);
  const stored = await db.one('select blob from sensor_keys');
  assert.equal(stored.blob.includes(Buffer.from('Anytime5221041972')), false, 'keys are stored encrypted');

  // "New phone": sign in again and fetch the keys.
  const login = await app.inject({ method: 'POST', url: '/v1/auth/login', payload: { email: 'a@example.com', password: 'correct horse battery' } });
  const keys = await app.inject({ method: 'GET', url: '/v1/sensors/keys', headers: { authorization: `Bearer ${login.json().token}` } });
  assert.deepEqual(keys.json().sensors[0].keys, KEYS);

  // Someone else can't take the sensor or read its keys.
  const b = await signup(app, 'b@example.com');
  const steal = await app.inject({ method: 'POST', url: '/v1/sensors/activate', headers: b.h, payload: { serial: '5221041972' } });
  assert.equal(steal.statusCode, 409);
  const bKeys = await app.inject({ method: 'GET', url: '/v1/sensors/keys', headers: b.h });
  assert.deepEqual(bKeys.json().sensors, []);
  const bPut = await app.inject({ method: 'PUT', url: '/v1/sensors/5221041972/keys', headers: b.h, payload: { keys: KEYS } });
  assert.equal(bPut.statusCode, 404);

  // Ending the sensor deletes the keys.
  const end = await app.inject({ method: 'POST', url: '/v1/sensors/5221041972/ended', headers: a.h, payload: { reason: 'expired' } });
  assert.equal(end.statusCode, 200);
  assert.equal((await db.one('select count(*)::int as n from sensor_keys')).n, 0);
  const again = await app.inject({ method: 'POST', url: '/v1/sensors/activate', headers: a.h, payload: { serial: '5221041972' } });
  assert.equal(again.json().error, 'sensor_already_used');
});

test('blocked sensors and invalid serials are refused', async () => {
  const { app, db } = env;
  const c = await signup(app, 'c@example.com');
  await db.query("insert into sensors (serial, status) values ('5221041973', 'blocked')");
  const r = await app.inject({ method: 'POST', url: '/v1/sensors/activate', headers: c.h, payload: { serial: '5221041973' } });
  assert.equal(r.statusCode, 403);
  const bad = await app.inject({ method: 'POST', url: '/v1/sensors/activate', headers: c.h, payload: { serial: 'a4522104' } });
  assert.equal(bad.statusCode, 400);
});

test('SSN check and report go through the relay and update the sensor', async () => {
  const { app, db, yuwellCalls } = env;
  const d = await signup(app, 'd@example.com');
  await app.inject({ method: 'POST', url: '/v1/sensors/activate', headers: d.h, payload: { serial: '5221041974' } });
  await app.inject({ method: 'POST', url: '/v1/sensors/5221041974/paired', headers: d.h, payload: { pairedAtMs: Date.now(), ssn: KEYS.ssn } });
  const check = await app.inject({ method: 'POST', url: '/v1/ssn/check', headers: d.h, payload: { ssn: KEYS.ssn, sn: 'Anytime5221041974' } });
  assert.deepEqual(check.json(), { isSuccess: true, haveNewCode: false });
  assert.equal(yuwellCalls.at(-1)[1].telOrEmail, 'd@example.com');
  const report = await app.inject({ method: 'POST', url: '/v1/ssn/report', headers: d.h, payload: { oldKrCode: KEYS.ssn, newKrCode: KEYS.ssn, updateResult: true, serial: '5221041974' } });
  assert.equal(report.json().isSuccess, true);
  assert.equal((await db.one("select ssn_status from sensors where serial = '5221041974'")).ssn_status, 'verified');
  const unauth = await app.inject({ method: 'POST', url: '/v1/ssn/check', payload: { ssn: KEYS.ssn } });
  assert.equal(unauth.statusCode, 401);
});

test('activation can be required (stock must be imported first)', async () => {
  const strict = await setup({ env: { ACTIVATION_REQUIRED: 'true' } });
  try {
    const u = await signup(strict.app, 'e@example.com');
    const r = await strict.app.inject({ method: 'POST', url: '/v1/sensors/activate', headers: u.h, payload: { serial: '5221041975' } });
    assert.equal(r.json().error, 'unknown_sensor');
    await strict.db.query("insert into sensors (serial) values ('5221041975')");
    const ok = await strict.app.inject({ method: 'POST', url: '/v1/sensors/activate', headers: u.h, payload: { serial: '5221041975' } });
    assert.equal(ok.statusCode, 200);
  } finally {
    await strict.close();
  }
});
