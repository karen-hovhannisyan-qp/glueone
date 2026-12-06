import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';

import { series, setup, signup } from './helpers.js';

let env;
before(async () => { env = await setup(); });
after(async () => env.close());

test('family follows a patient, sees readings and gets low alerts once', async () => {
  const { app, pushed, clock } = env;
  const patient = await signup(app, 'zainab@example.com');
  await app.inject({ method: 'PATCH', url: '/v1/me', headers: patient.h, payload: { name: 'Zainab', alertSettings: { lowMgdl: 70, highMgdl: 250 } } });
  const mum = await signup(app, 'mum@example.com', { language: 'ar' });

  const invite = await app.inject({ method: 'POST', url: '/v1/shares', headers: patient.h, payload: { kind: 'follower', label: 'Mum' } });
  assert.equal(invite.statusCode, 201);
  const code = invite.json().code;
  assert.match(code, /^[A-HJKMNP-Z2-9]{8}$/);

  const self = await app.inject({ method: 'POST', url: '/v1/shares/accept', headers: patient.h, payload: { code } });
  assert.equal(self.json().error, 'own_code');
  const accept = await app.inject({ method: 'POST', url: '/v1/shares/accept', headers: mum.h, payload: { code: code.toLowerCase().replace(/(....)/, '$1-') } });
  assert.equal(accept.statusCode, 200);
  assert.equal(accept.json().name, 'Zainab');
  const reuse = await app.inject({ method: 'POST', url: '/v1/shares/accept', headers: mum.h, payload: { code } });
  assert.equal(reuse.statusCode, 404, 'codes are single use');

  const now = Date.now();
  clock.now = now;
  const up = await app.inject({ method: 'POST', url: '/v1/sync/readings', headers: patient.h, payload: { sensorSerial: '5221041971', readings: series(20, now, (i) => 120 - i * 3).map((r) => ({ ...r, trend: -1 })) } });
  assert.equal(up.json().stored, 20);
  assert.equal(pushed.length, 1, 'latest reading 63 mg/dL is below the low alert');
  assert.equal(pushed[0].userId, mum.user.id);
  assert.match(pushed[0].title, /Zainab/);
  assert.match(pushed[0].body, /63/);
  assert.match(pushed[0].body, /ينخفض/, 'Arabic for a follower whose app is in Arabic');

  // Same low again 3 minutes later: no repeat within 30 minutes.
  await app.inject({ method: 'POST', url: '/v1/sync/readings', headers: patient.h, payload: { sensorSerial: '5221041971', readings: [{ id: 20, t: now + 180_000, mgdl: 62 }] } });
  assert.equal(pushed.length, 1);
  // But an urgent low is more severe, so it goes out.
  await app.inject({ method: 'POST', url: '/v1/sync/readings', headers: patient.h, payload: { sensorSerial: '5221041971', readings: [{ id: 21, t: now + 360_000, mgdl: 50 }] } });
  assert.equal(pushed.length, 2);
  assert.equal(pushed[1].urgent, true);

  const following = await app.inject({ method: 'GET', url: '/v1/following', headers: mum.h });
  assert.equal(following.json().following[0].latest.mgdl, 50);
  const rd = await app.inject({ method: 'GET', url: `/v1/following/${patient.user.id}/readings?from=${now - 3_600_000}&to=${now + 3_600_000}`, headers: mum.h });
  assert.equal(rd.json().readings.length, 22);

  const stranger = await signup(app, 'stranger@example.com');
  const nope = await app.inject({ method: 'GET', url: `/v1/following/${patient.user.id}/readings`, headers: stranger.h });
  assert.equal(nope.statusCode, 404);

  // Patient revokes: the follower loses access.
  const shares = await app.inject({ method: 'GET', url: '/v1/shares', headers: patient.h });
  const active = shares.json().shares.find((s) => s.status === 'active');
  assert.equal(active.followerEmail, 'mum@example.com');
  await app.inject({ method: 'DELETE', url: `/v1/shares/${active.id}`, headers: patient.h });
  const gone = await app.inject({ method: 'GET', url: `/v1/following/${patient.user.id}/readings`, headers: mum.h });
  assert.equal(gone.statusCode, 404);
});

test('free plan limits followers; no-data alert after silence', async () => {
  const { app, pushed, clock, services } = env;
  const p = await signup(app, 'limits@example.com');
  const f1 = await signup(app, 'f1@example.com');
  const f2 = await signup(app, 'f2@example.com');
  for (const f of [f1, f2]) {
    const inv = await app.inject({ method: 'POST', url: '/v1/shares', headers: p.h, payload: { kind: 'follower' } });
    await app.inject({ method: 'POST', url: '/v1/shares/accept', headers: f.h, payload: { code: inv.json().code } });
  }
  const third = await app.inject({ method: 'POST', url: '/v1/shares', headers: p.h, payload: { kind: 'follower' } });
  assert.equal(third.statusCode, 402);
  assert.equal(third.json().error, 'follower_limit');

  const t0 = Date.now();
  clock.now = t0;
  await app.inject({ method: 'POST', url: '/v1/sync/readings', headers: p.h, payload: { sensorSerial: '5221041980', readings: series(5, t0, () => 110) } });
  const before = pushed.length;
  clock.now = t0 + 40 * 60_000;
  assert.equal(await services.alerts.checkSignalLoss(), 1);
  assert.equal(pushed.length, before + 2, 'both followers');
  assert.match(pushed.at(-1).body, /40 minutes/);
  assert.equal(await services.alerts.checkSignalLoss(), 0, 'only once per silence');
});

test('journal sync keeps the newest version', async () => {
  const { app } = env;
  const u = await signup(app, 'journal@example.com');
  const id = '0f8fad5b-d9cb-469f-a165-70867728950e';
  const t = Date.now() - 3_600_000;
  await app.inject({ method: 'POST', url: '/v1/sync/journal', headers: u.h, payload: { entries: [{ id, kind: 'meal', t, title: 'Dolma', mealType: 1, carbs: 70, updatedAt: t + 10 }] } });
  const stale = await app.inject({ method: 'POST', url: '/v1/sync/journal', headers: u.h, payload: { entries: [{ id, kind: 'meal', t, title: 'Old', updatedAt: t + 5 }] } });
  assert.equal(stale.json().stored, 0);
  await app.inject({ method: 'POST', url: '/v1/sync/journal', headers: u.h, payload: { entries: [{ id, kind: 'meal', t, title: 'Dolma with salad', updatedAt: t + 20 }] } });
  const got = await app.inject({ method: 'GET', url: '/v1/sync/journal', headers: u.h });
  assert.equal(got.json().entries.length, 1);
  assert.equal(got.json().entries[0].title, 'Dolma with salad');
});
