import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';

import { setup, signup } from './helpers.js';

let env;
before(async () => { env = await setup(); });
after(async () => env.close());

test('sign up, sign in, profile, sign out', async () => {
  const { app } = env;
  const s = await signup(app, 'Layla@Example.com', { language: 'ar' });
  assert.equal(s.user.email, 'layla@example.com');
  assert.equal(s.user.language, 'ar');

  const dup = await app.inject({ method: 'POST', url: '/v1/auth/signup', payload: { email: 'layla@example.com', password: 'another password', consent: { version: 'x', healthData: true } } });
  assert.equal(dup.statusCode, 409);

  const noConsent = await app.inject({ method: 'POST', url: '/v1/auth/signup', payload: { email: 'x@example.com', password: 'another password', consent: { version: 'x', healthData: false } } });
  assert.equal(noConsent.statusCode, 400);

  const bad = await app.inject({ method: 'POST', url: '/v1/auth/login', payload: { email: 'layla@example.com', password: 'wrong password' } });
  assert.equal(bad.statusCode, 401);
  const ok = await app.inject({ method: 'POST', url: '/v1/auth/login', payload: { email: 'LAYLA@example.com', password: 'correct horse battery' } });
  assert.equal(ok.statusCode, 200);

  const me = await app.inject({ method: 'GET', url: '/v1/me', headers: s.h });
  assert.equal(me.json().plan.id, 'free');
  assert.equal(me.json().plan.features.maxFollowers, 2);

  const patch = await app.inject({ method: 'PATCH', url: '/v1/me', headers: s.h, payload: { name: 'Layla', alertSettings: { lowMgdl: 75, highMgdl: 220 } } });
  assert.equal(patch.json().user.alertSettings.lowMgdl, 75);

  await app.inject({ method: 'POST', url: '/v1/auth/logout', headers: s.h });
  assert.equal((await app.inject({ method: 'GET', url: '/v1/me', headers: s.h })).statusCode, 401);
});

test('password reset by emailed code', async () => {
  const { app, mails } = env;
  await signup(app, 'reset@example.com');
  const r = await app.inject({ method: 'POST', url: '/v1/auth/password/forgot', payload: { email: 'reset@example.com' } });
  assert.equal(r.statusCode, 200);
  const unknown = await app.inject({ method: 'POST', url: '/v1/auth/password/forgot', payload: { email: 'nobody@example.com' } });
  assert.equal(unknown.statusCode, 200); // no account enumeration
  const code = mails.at(-1).text.match(/\b(\d{6})\b/)[1];
  const wrong = await app.inject({ method: 'POST', url: '/v1/auth/password/reset', payload: { email: 'reset@example.com', code: '000000' === code ? '111111' : '000000', password: 'brand new password' } });
  assert.equal(wrong.statusCode, 400);
  const ok = await app.inject({ method: 'POST', url: '/v1/auth/password/reset', payload: { email: 'reset@example.com', code, password: 'brand new password' } });
  assert.equal(ok.statusCode, 200);
  const login = await app.inject({ method: 'POST', url: '/v1/auth/login', payload: { email: 'reset@example.com', password: 'brand new password' } });
  assert.equal(login.statusCode, 200);
});

test('account deletion removes personal data and keeps anonymous sensor stock', async () => {
  const { app, db } = env;
  const s = await signup(app, 'delete@example.com');
  await app.inject({ method: 'POST', url: '/v1/sensors/activate', headers: s.h, payload: { serial: '5221041971' } });
  await app.inject({ method: 'POST', url: '/v1/sensors/5221041971/paired', headers: s.h, payload: { pairedAtMs: Date.now(), ssn: '23C3147590030124000J3' } });
  await app.inject({ method: 'POST', url: '/v1/sync/readings', headers: s.h, payload: { sensorSerial: '5221041971', readings: [{ id: 15, t: Date.now(), mgdl: 120 }] } });

  const wrongPw = await app.inject({ method: 'DELETE', url: '/v1/me', headers: s.h, payload: { password: 'nope nope nope' } });
  assert.equal(wrongPw.statusCode, 401);
  const del = await app.inject({ method: 'DELETE', url: '/v1/me', headers: s.h, payload: { password: 'correct horse battery' } });
  assert.equal(del.statusCode, 200);

  assert.equal((await db.one('select count(*)::int as n from users where id = $1', [s.user.id])).n, 0);
  assert.equal((await db.one('select count(*)::int as n from readings where user_id = $1', [s.user.id])).n, 0);
  const sensor = await db.one("select user_id, ssn, status from sensors where serial = '5221041971'");
  assert.equal(sensor.user_id, null);
  assert.equal(sensor.ssn, null);
  assert.equal(sensor.status, 'paired');
});
