import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';

import { passwordProblem, totpCode } from '../src/security.js';
import { portalUser, setup, signup } from './helpers.js';

let env;
before(async () => { env = await setup(); });
after(async () => env.close());

const login = (app, email, password, ip) =>
  app.inject({ method: 'POST', url: '/v1/auth/login', payload: { email, password }, headers: ip ? { 'x-forwarded-for': ip } : {} });

test('weak and common passwords are refused', () => {
  assert.equal(passwordProblem('short'), 'password_too_short');
  assert.equal(passwordProblem('password123'), 'password_too_common');
  assert.equal(passwordProblem('Password123'), 'password_too_common');
  assert.equal(passwordProblem('aaaaaaaaaa'), 'password_too_common');
  assert.equal(passwordProblem('123456789012'), 'password_too_common');
  assert.equal(passwordProblem('zainab.kareem!2026', 'zainab.kareem@example.com'), 'password_too_common');
  assert.equal(passwordProblem('correct horse battery', 'zainab@example.com'), null);
});

test('sign-up and password change refuse a common password', async () => {
  const { app } = env;
  const r = await app.inject({ method: 'POST', url: '/v1/auth/signup', payload: { email: 'weak@example.com', password: 'iloveyou1', consent: { version: '2026-11', healthData: true } } });
  assert.equal(r.json().error, 'password_too_common');
  const s = await signup(app, 'strong@example.com');
  const c = await app.inject({ method: 'POST', url: '/v1/auth/password/change', headers: s.h, payload: { current: 'correct horse battery', password: 'strong-at-example' } });
  assert.equal(c.json().error, 'password_too_common');
});

test('an account is locked for 15 minutes after 10 wrong passwords, even with the right one', async () => {
  const { app, db } = env;
  const { user } = await signup(app, 'target@example.com');
  for (let i = 1; i <= 10; i++) {
    const r = await login(app, 'target@example.com', `wrong password ${i}`, `10.1.0.${i}`);
    assert.equal(r.statusCode, 401, `attempt ${i}`);
  }
  const locked = await login(app, 'target@example.com', 'correct horse battery', '10.1.0.99');
  assert.equal(locked.statusCode, 423);
  assert.equal(locked.json().error, 'account_locked');
  const audit = await db.one("select count(*)::int n from audit_log where action = 'auth.locked' and target_id = $1", [user.id]);
  assert.equal(audit.n, 1);
  const failed = await db.one("select count(*)::int n from audit_log where action = 'auth.login_failed' and target_id = $1", [user.id]);
  assert.equal(failed.n, 9);

  // The lock expires: the right password works again and the counter is reset.
  await db.query("update users set locked_until = now() - interval '1 second' where id = $1", [user.id]);
  const ok = await login(app, 'target@example.com', 'correct horse battery', '10.1.0.100');
  assert.equal(ok.statusCode, 200);
  const u = await db.one('select failed_logins, locked_until from users where id = $1', [user.id]);
  assert.equal(u.failed_logins, 0);
  assert.equal(u.locked_until, null);
});

test('a password reset clears the lock', async () => {
  const { app, db, mails } = env;
  const { user } = await signup(app, 'relock@example.com');
  await db.query("update users set failed_logins = 10, locked_until = now() + interval '15 minutes' where id = $1", [user.id]);
  await app.inject({ method: 'POST', url: '/v1/auth/password/forgot', payload: { email: 'relock@example.com' } });
  const code = mails.at(-1).text.match(/\d{6}/)[0];
  const r = await app.inject({ method: 'POST', url: '/v1/auth/password/reset', payload: { email: 'relock@example.com', code, password: 'another good phrase' } });
  assert.equal(r.statusCode, 200);
  assert.equal((await login(app, 'relock@example.com', 'another good phrase')).statusCode, 200);
});

test('too many sign-in attempts from one address are rate limited', async () => {
  const { app } = env;
  let last;
  for (let i = 0; i < 11; i++) last = await login(app, `nobody${i}@example.com`, 'whatever pass', '10.2.0.1');
  assert.equal(last.statusCode, 429);
  assert.equal(last.json().error, 'rate_limited');
});

test('portal: an authenticator code works once, wrong codes count towards the lock, secrets are encrypted at rest', async () => {
  const { app, db } = env;
  const { user, secret } = await portalUser(db, { email: 'once@gluone.test', role: 'support' });
  const stored = await db.one('select totp_secret from users where id = $1', [user.id]);
  assert.match(stored.totp_secret, /^enc:/);
  assert.ok(!stored.totp_secret.includes(secret));

  const code = totpCode(secret);
  const first = await app.inject({ method: 'POST', url: '/v1/portal/login', payload: { email: 'once@gluone.test', password: 'portal password 1', code }, headers: { 'x-forwarded-for': '10.3.0.1' } });
  assert.equal(first.statusCode, 200);
  const replay = await app.inject({ method: 'POST', url: '/v1/portal/login', payload: { email: 'once@gluone.test', password: 'portal password 1', code }, headers: { 'x-forwarded-for': '10.3.0.2' } });
  assert.equal(replay.json().error, 'invalid_totp');

  for (let i = 0; i < 9; i++) {
    await app.inject({ method: 'POST', url: '/v1/portal/login', payload: { email: 'once@gluone.test', password: 'portal password 1', code: '000000' }, headers: { 'x-forwarded-for': `10.3.1.${i}` } });
  }
  const locked = await app.inject({ method: 'POST', url: '/v1/portal/login', payload: { email: 'once@gluone.test', password: 'portal password 1', code: totpCode(secret, Date.now() + 60_000) }, headers: { 'x-forwarded-for': '10.3.2.1' } });
  assert.equal(locked.json().error, 'account_locked');
});

test('security headers and no caching of API responses', async () => {
  const { app } = env;
  const r = await app.inject({ method: 'GET', url: '/v1/plans' });
  assert.equal(r.headers['cache-control'], 'no-store');
  assert.match(r.headers['permissions-policy'], /camera=\(\)/);
  assert.equal(r.headers['x-content-type-options'], 'nosniff');
  assert.match(r.headers['content-security-policy'], /default-src 'self'/);
  const big = await app.inject({ method: 'POST', url: '/v1/auth/login', payload: { email: 'x@example.com', password: 'p'.repeat(300 * 1024) } });
  assert.equal(big.statusCode, 413);
});
