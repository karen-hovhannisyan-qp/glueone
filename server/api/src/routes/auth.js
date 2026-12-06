// Accounts for the app: sign up, sign in, password reset, sign out.
import { EMAIL_RE, HttpError, publicUser } from '../http.js';
import { dummyVerify, hashPassword, newNumericCode, newToken, passwordProblem, sha256, verifyPassword } from '../security.js';
import { t } from '../services/i18n.js';
import { createLoginGuard } from '../services/loginGuard.js';

export async function createSession(db, userId, kind, req, { scope = 'full', ttlMs }) {
  const token = newToken();
  await db.query(
    `insert into sessions (user_id, token_hash, kind, scope, expires_at, user_agent, ip)
     values ($1, $2, $3, $4, now() + ($5 || ' milliseconds')::interval, $6, $7)`,
    [userId, sha256(token), kind, scope, String(ttlMs), String(req.headers['user-agent'] || '').slice(0, 200), req.ip],
  );
  return token;
}

const authLimit = { config: { rateLimit: { max: 10, timeWindow: '1 minute' } } };

export default async function authRoutes(app, { db, config, services }) {
  const guard = createLoginGuard(db);
  const appTtl = config.appSessionDays * 86_400_000;

  app.post('/v1/auth/signup', {
    ...authLimit,
    schema: {
      body: {
        type: 'object',
        required: ['email', 'password', 'consent'],
        properties: {
          email: { type: 'string', maxLength: 200 },
          password: { type: 'string' },
          name: { type: 'string', maxLength: 100 },
          language: { type: 'string', enum: ['en', 'ar', 'ckb'] },
          consent: { type: 'object', required: ['version', 'healthData'], properties: { version: { type: 'string' }, healthData: { const: true } } },
        },
      },
    },
  }, async (req, reply) => {
    const email = req.body.email.trim().toLowerCase();
    if (!EMAIL_RE.test(email)) throw new HttpError(400, 'invalid_email');
    const problem = passwordProblem(req.body.password, email);
    if (problem) throw new HttpError(400, problem);
    const exists = await db.one('select 1 from users where lower(email) = $1', [email]);
    if (exists) throw new HttpError(409, 'email_taken');
    const user = await db.one(
      `insert into users (email, password_hash, name, language, consent_version, consent_at)
       values ($1, $2, $3, $4, $5, now()) returning *`,
      [email, await hashPassword(req.body.password), (req.body.name || '').trim(), req.body.language || 'en', req.body.consent.version],
    );
    const token = await createSession(db, user.id, 'app', req, { ttlMs: appTtl });
    reply.code(201);
    return { token, user: publicUser(user) };
  });

  app.post('/v1/auth/login', {
    ...authLimit,
    schema: { body: { type: 'object', required: ['email', 'password'], properties: { email: { type: 'string' }, password: { type: 'string' } } } },
  }, async (req) => {
    const user = await db.one('select * from users where lower(email) = $1', [req.body.email.trim().toLowerCase()]);
    if (!user) {
      await dummyVerify(req.body.password);
      throw new HttpError(401, 'invalid_credentials');
    }
    if (guard.lockedUntil(user)) {
      await dummyVerify(req.body.password);
      throw new HttpError(423, 'account_locked');
    }
    if (!(await verifyPassword(req.body.password, user.password_hash))) {
      await guard.failed(user, req, 'password');
      throw new HttpError(401, 'invalid_credentials');
    }
    if (user.disabled_at) throw new HttpError(403, 'account_disabled');
    await guard.succeeded(user);
    const token = await createSession(db, user.id, 'app', req, { ttlMs: appTtl });
    return { token, user: publicUser(user) };
  });

  app.post('/v1/auth/logout', { preHandler: app.authAnyScope }, async (req) => {
    await db.query('delete from sessions where id = $1', [req.session.id]);
    return { ok: true };
  });

  // Always answers 200 so the endpoint can't be used to find out which emails have accounts.
  app.post('/v1/auth/password/forgot', {
    ...authLimit,
    schema: { body: { type: 'object', required: ['email'], properties: { email: { type: 'string' } } } },
  }, async (req) => {
    const user = await db.one('select id, email, language from users where lower(email) = $1 and disabled_at is null', [req.body.email.trim().toLowerCase()]);
    if (user) {
      const code = newNumericCode();
      await db.query(
        `insert into password_resets (user_id, code_hash, expires_at) values ($1, $2, now() + interval '30 minutes')
         on conflict (user_id) do update set code_hash = excluded.code_hash, expires_at = excluded.expires_at, attempts = 0`,
        [user.id, sha256(`${user.id}:${code}`)],
      );
      await services.mailer.send(user.email, t(user.language, 'reset_subject'), t(user.language, 'reset_body', { code }));
    }
    return { ok: true };
  });

  app.post('/v1/auth/password/reset', {
    ...authLimit,
    schema: { body: { type: 'object', required: ['email', 'code', 'password'], properties: { email: { type: 'string' }, code: { type: 'string' }, password: { type: 'string' } } } },
  }, async (req) => {
    const problem = passwordProblem(req.body.password, req.body.email);
    if (problem) throw new HttpError(400, problem);
    const row = await db.one(
      `select u.id, r.code_hash, r.attempts from users u join password_resets r on r.user_id = u.id
        where lower(u.email) = $1 and r.expires_at > now()`,
      [req.body.email.trim().toLowerCase()],
    );
    if (!row || row.attempts >= 5) throw new HttpError(400, 'invalid_code');
    if (!sha256(`${row.id}:${String(req.body.code).trim()}`).equals(row.code_hash)) {
      await db.query('update password_resets set attempts = attempts + 1 where user_id = $1', [row.id]);
      throw new HttpError(400, 'invalid_code');
    }
    await db.tx(async (tx) => {
      await tx.query('update users set password_hash = $2, must_change_password = false, failed_logins = 0, locked_until = null where id = $1', [row.id, await hashPassword(req.body.password)]);
      await tx.query('delete from password_resets where user_id = $1', [row.id]);
      await tx.query('delete from sessions where user_id = $1', [row.id]);
    });
    return { ok: true };
  });

  app.post('/v1/auth/password/change', {
    preHandler: app.authAnyScope,
    schema: { body: { type: 'object', required: ['current', 'password'], properties: { current: { type: 'string' }, password: { type: 'string' } } } },
  }, async (req) => {
    if (!(await verifyPassword(req.body.current, req.user.password_hash))) throw new HttpError(401, 'invalid_credentials');
    const problem = passwordProblem(req.body.password, req.user.email);
    if (problem) throw new HttpError(400, problem);
    await db.query('update users set password_hash = $2, must_change_password = false where id = $1', [req.user.id, await hashPassword(req.body.password)]);
    await db.query('delete from sessions where user_id = $1 and id <> $2', [req.user.id, req.session.id]);
    return { ok: true };
  });
}
