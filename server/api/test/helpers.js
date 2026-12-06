// Test harness: a real PostgreSQL database (TEST_DATABASE_URL), a fresh schema per test file, fake outside services.
import { randomBytes } from 'node:crypto';

import { buildApp, createServices } from '../src/app.js';
import { loadConfig } from '../src/config.js';
import { createDb } from '../src/db.js';
import { createMailer } from '../src/services/mailer.js';
import { hashPassword, sealTotpSecret, totpCode } from '../src/security.js';

export const TEST_DB = process.env.TEST_DATABASE_URL || 'postgres://postgres@127.0.0.1:55432/gluone_test';

export async function setup({ env = {}, overrides = {} } = {}) {
  const db = createDb(TEST_DB, { max: 4 });
  await db.query('drop schema if exists public cascade; create schema public;');
  await db.migrate();
  const config = loadConfig({ SENSOR_KEY_SECRET: randomBytes(32).toString('base64'), PUBLIC_URL: 'http://localhost', ...env });

  const pushed = [];
  const clock = { now: Date.now() };
  const yuwellCalls = [];
  const fakes = {
    mailer: createMailer({}, { info() {} }),
    push: { sent: pushed, async sendToUser(userId, msg) { pushed.push({ userId, ...msg }); return 1; } },
    yuwell: {
      calls: yuwellCalls,
      async querySsn(args) { yuwellCalls.push(['check', args]); return { isSuccess: true, haveNewCode: false }; },
      async submitResult(args) { yuwellCalls.push(['report', args]); return { isSuccess: true }; },
    },
    apple: null,
    google: null,
    now: () => clock.now,
    ...overrides,
  };
  const services = await createServices(config, db, { info() {}, warn() {} }, fakes);
  useSecretbox(services.secretbox);
  const app = await buildApp({ config, db, services, logger: false });
  await app.ready();
  return { app, db, config, services, pushed, clock, mails: fakes.mailer.sent, yuwellCalls, close: async () => { await app.close(); await db.end(); } };
}

export async function signup(app, email, extra = {}) {
  const r = await app.inject({
    method: 'POST', url: '/v1/auth/signup',
    payload: { email, password: 'correct horse battery', name: email.split('@')[0], consent: { version: '2026-11', healthData: true }, ...extra },
  });
  if (r.statusCode !== 201) throw new Error(`signup failed ${r.statusCode} ${r.body}`);
  const j = r.json();
  return { token: j.token, user: j.user, h: { authorization: `Bearer ${j.token}` } };
}

let secretboxForTests = null;
/** Tests call setup() first; it registers the secretbox so portal users get encrypted authenticator secrets. */
export function useSecretbox(sb) { secretboxForTests = sb; }

export async function portalUser(db, { email, role, totp = true }) {
  const secret = 'JBSWY3DPEHPK3PXP';
  const u = await db.one(
    'insert into users (email, password_hash, name, role, totp_enabled) values ($1, $2, $3, $4, $5) returning *',
    [email, await hashPassword('portal password 1'), email.split('@')[0], role, totp],
  );
  if (totp) await db.query('update users set totp_secret = $2 where id = $1', [u.id, sealTotpSecret(secretboxForTests, secret, u.id)]);
  return { user: u, secret };
}

export async function portalLogin(app, email, secret) {
  const r = await app.inject({ method: 'POST', url: '/v1/portal/login', payload: { email, password: 'portal password 1', code: secret ? totpCode(secret) : undefined } });
  if (r.statusCode !== 200) throw new Error(`portal login failed ${r.statusCode} ${r.body}`);
  const cookie = r.cookies.find((c) => c.name === 'glu_portal');
  return { cookie: `glu_portal=${cookie.value}`, body: r.json(), h: { cookie: `glu_portal=${cookie.value}`, 'x-glu-portal': '1' } };
}

/** n readings every 3 minutes ending at `endMs`, values from fn(i). */
export function series(n, endMs, fn) {
  return Array.from({ length: n }, (_, i) => ({ id: i, t: endMs - (n - 1 - i) * 180_000, mgdl: fn(i), trend: 0 }));
}
