import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';

import { totpCode } from '../src/security.js';
import { portalLogin, portalUser, series, setup, signup } from './helpers.js';

let env;
before(async () => { env = await setup(); });
after(async () => env.close());

test('portal sign-in requires an authenticator code; first sign-in enrolls it', async () => {
  const { app, db } = env;
  await portalUser(db, { email: 'new.support@gluone.test', role: 'support', totp: false });
  const login = await app.inject({ method: 'POST', url: '/v1/portal/login', payload: { email: 'new.support@gluone.test', password: 'portal password 1' } });
  assert.equal(login.json().totpSetupRequired, true);
  const cookie = `glu_portal=${login.cookies[0].value}`;
  const h = { cookie, 'x-glu-portal': '1' };

  const blocked = await app.inject({ method: 'GET', url: '/v1/portal/stats', headers: h });
  assert.equal(blocked.json().error, 'totp_setup_required');
  const setupR = await app.inject({ method: 'GET', url: '/v1/portal/totp/setup', headers: h });
  assert.match(setupR.json().uri, /^otpauth:\/\/totp\/Glu-One:/);
  const enable = await app.inject({ method: 'POST', url: '/v1/portal/totp/enable', headers: h, payload: { code: totpCode(setupR.json().secret) } });
  assert.equal(enable.statusCode, 200);
  assert.equal((await app.inject({ method: 'GET', url: '/v1/portal/stats', headers: h })).statusCode, 200);

  const noCode = await app.inject({ method: 'POST', url: '/v1/portal/login', payload: { email: 'new.support@gluone.test', password: 'portal password 1' } });
  assert.equal(noCode.json().error, 'totp_required');

  // Patients can't use the portal.
  await signup(app, 'patient.only@example.com');
  const patient = await app.inject({ method: 'POST', url: '/v1/portal/login', payload: { email: 'patient.only@example.com', password: 'correct horse battery' } });
  assert.equal(patient.statusCode, 401);
});

test('cookie requests that change data need the portal header (CSRF)', async () => {
  const { app, db } = env;
  const { secret } = await portalUser(db, { email: 'csrf@gluone.test', role: 'admin' });
  const s = await portalLogin(app, 'csrf@gluone.test', secret);
  const noHeader = await app.inject({ method: 'POST', url: '/v1/portal/clinics', headers: { cookie: s.cookie }, payload: { name: 'Erbil Diabetes Centre' } });
  assert.equal(noHeader.statusCode, 403);
  const ok = await app.inject({ method: 'POST', url: '/v1/portal/clinics', headers: s.h, payload: { name: 'Erbil Diabetes Centre' } });
  assert.equal(ok.statusCode, 201);
  // An app token can't be used on portal endpoints.
  const appUser = await app.inject({ method: 'POST', url: '/v1/auth/login', payload: { email: 'csrf@gluone.test', password: 'portal password 1' } });
  const viaApp = await app.inject({ method: 'GET', url: '/v1/portal/stats', headers: { authorization: `Bearer ${appUser.json().token}` } });
  assert.equal(viaApp.json().error, 'portal_session_required');
});

test('staff manage sensor stock, clinics and plans but never see glucose', async () => {
  const { app, db, mails } = env;
  const { secret } = await portalUser(db, { email: 'ops@gluone.test', role: 'support' });
  const s = await portalLogin(app, 'ops@gluone.test', secret);

  const imp = await app.inject({ method: 'POST', url: '/v1/portal/sensors/import', headers: s.h, payload: { rows: [{ serial: 'a45221041990', batch: 'B-2026-11' }, { serial: '5221041991', batch: 'B-2026-11' }, { serial: '5221041991' }, { serial: 'garbage' }] } });
  assert.deepEqual(imp.json(), { added: 2, skipped: 0, invalid: ['garbage'] });
  const list = await app.inject({ method: 'GET', url: '/v1/portal/sensors?q=B-2026-11', headers: s.h });
  assert.equal(list.json().sensors.length, 2);
  const block = await app.inject({ method: 'PATCH', url: '/v1/portal/sensors/5221041991', headers: s.h, payload: { status: 'blocked', notes: 'damaged box' } });
  assert.equal(block.json().sensor.status, 'blocked');

  const clinic = await app.inject({ method: 'POST', url: '/v1/portal/clinics', headers: s.h, payload: { name: 'Baghdad Endocrine Clinic', city: 'Baghdad' } });
  const add = await app.inject({ method: 'POST', url: `/v1/portal/clinics/${clinic.json().clinic.id}/members`, headers: s.h, payload: { email: 'dr.ali@clinic.test', name: 'Dr Ali' } });
  assert.equal(add.statusCode, 201);
  assert.ok(add.json().temporaryPassword);
  assert.match(mails.at(-1).text, /dr\.ali@clinic\.test/);

  const doctorOnly = await app.inject({ method: 'GET', url: '/v1/portal/patients', headers: s.h });
  assert.equal(doctorOnly.statusCode, 403, 'staff have no access to patient glucose');

  const planEdit = await app.inject({ method: 'PUT', url: '/v1/portal/plans/free', headers: s.h, payload: { name: 'Free', features: { maxFollowers: 3, historyDays: 90 } } });
  assert.equal(planEdit.statusCode, 403, 'plans are admin-only');
});

test('a doctor links a patient by code and sees an audited report', async () => {
  const { app, db } = env;
  const clinic = await db.one("insert into clinics (name) values ('Mosul Clinic') returning id");
  const { user: doc, secret } = await portalUser(db, { email: 'dr.sara@clinic.test', role: 'clinician' });
  await db.query('insert into clinic_members (clinic_id, user_id) values ($1, $2)', [clinic.id, doc.id]);
  const d = await portalLogin(app, 'dr.sara@clinic.test', secret);

  const p = await signup(app, 'noor@example.com');
  await app.inject({ method: 'PATCH', url: '/v1/me', headers: p.h, payload: { name: 'Noor' } });
  const now = Date.now();
  await app.inject({ method: 'POST', url: '/v1/sync/readings', headers: p.h, payload: { sensorSerial: '5221041999', readings: series(480, now, (i) => (i % 10 === 0 ? 200 : 120)) } });
  const code = (await app.inject({ method: 'POST', url: '/v1/shares', headers: p.h, payload: { kind: 'clinic' } })).json().code;

  const followerUse = await app.inject({ method: 'POST', url: '/v1/shares/accept', headers: (await signup(app, 'nosy@example.com')).h, payload: { code } });
  assert.equal(followerUse.json().error, 'clinic_code');

  const link = await app.inject({ method: 'POST', url: '/v1/portal/patients/link', headers: d.h, payload: { code } });
  assert.equal(link.json().patient.name, 'Noor');
  const list = await app.inject({ method: 'GET', url: '/v1/portal/patients', headers: d.h });
  assert.equal(list.json().patients[0].days14.inRange, 90);

  const sum = await app.inject({ method: 'GET', url: `/v1/portal/patients/${p.user.id}/summary?days=14&tz=180`, headers: d.h });
  assert.equal(sum.statusCode, 200);
  assert.equal(sum.json().stats.count, 480);
  assert.equal(Math.round(sum.json().stats.timeInRanges.inRange), 90);
  assert.equal(sum.json().agp.length, 96);
  const audit = await db.one("select count(*)::int as n from audit_log where action = 'patient.view' and target_id = $1 and actor_id = $2", [p.user.id, doc.id]);
  assert.equal(audit.n, 1);

  // A doctor from another clinic can't open the patient.
  const other = await portalUser(db, { email: 'dr.other@clinic.test', role: 'clinician' });
  const o = await portalLogin(app, 'dr.other@clinic.test', other.secret);
  const denied = await app.inject({ method: 'GET', url: `/v1/portal/patients/${p.user.id}/summary`, headers: o.h });
  assert.equal(denied.statusCode, 404);

  // The patient stops sharing in the app: the doctor loses access.
  const shares = (await app.inject({ method: 'GET', url: '/v1/shares', headers: p.h })).json().shares;
  await app.inject({ method: 'DELETE', url: `/v1/shares/${shares[0].id}`, headers: p.h });
  const after = await app.inject({ method: 'GET', url: `/v1/portal/patients/${p.user.id}/summary`, headers: d.h });
  assert.equal(after.statusCode, 404);
});

test('an administrator can delete an account on request; support staff cannot', async () => {
  const { app, db } = env;
  const { token, user } = await signup(app, 'delete.me@example.com');
  await app.inject({ method: 'POST', url: '/v1/sync/readings', headers: { authorization: `Bearer ${token}` }, payload: { sensorSerial: '5221049999', readings: series(5, Date.now(), () => 120) } });
  assert.equal((await db.one('select count(*)::int n from readings where user_id = $1', [user.id])).n, 5);

  const sup = await portalUser(db, { email: 'support.del@gluone.test', role: 'support' });
  const ss = await portalLogin(app, 'support.del@gluone.test', sup.secret);
  const denied = await app.inject({ method: 'DELETE', url: `/v1/portal/users/${user.id}`, headers: ss.h, payload: { confirmEmail: 'delete.me@example.com' } });
  assert.equal(denied.statusCode, 403);

  const adm = await portalUser(db, { email: 'admin.del@gluone.test', role: 'admin' });
  const as = await portalLogin(app, 'admin.del@gluone.test', adm.secret);
  const wrong = await app.inject({ method: 'DELETE', url: `/v1/portal/users/${user.id}`, headers: as.h, payload: { confirmEmail: 'someone.else@example.com' } });
  assert.equal(wrong.json().error, 'confirm_email_mismatch');
  const staffTarget = await app.inject({ method: 'DELETE', url: `/v1/portal/users/${sup.user.id}`, headers: as.h, payload: { confirmEmail: 'support.del@gluone.test' } });
  assert.equal(staffTarget.json().error, 'cannot_delete_staff');

  const ok = await app.inject({ method: 'DELETE', url: `/v1/portal/users/${user.id}`, headers: as.h, payload: { confirmEmail: ' Delete.Me@example.com ' } });
  assert.equal(ok.statusCode, 200);
  assert.equal((await db.one('select count(*)::int n from users where id = $1', [user.id])).n, 0);
  assert.equal((await db.one('select count(*)::int n from readings where user_id = $1', [user.id])).n, 0);
  const me = await app.inject({ method: 'GET', url: '/v1/me', headers: { authorization: `Bearer ${token}` } });
  assert.equal(me.statusCode, 401);
  const logged = await db.one("select count(*)::int n from audit_log where action = 'user.delete' and target_id = $1", [user.id]);
  assert.equal(logged.n, 1);
});
