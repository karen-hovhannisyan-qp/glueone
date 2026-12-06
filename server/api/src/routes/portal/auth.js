// Portal sign-in for staff and doctors: password plus a required authenticator-app code (TOTP).
import { HttpError, PORTAL_COOKIE, isPortalRole, publicUser } from '../../http.js';
import { dummyVerify, newTotpSecret, openTotpSecret, sealTotpSecret, totpUri, verifyPassword, verifyTotp } from '../../security.js';
import { createLoginGuard } from '../../services/loginGuard.js';
import { createSession } from '../auth.js';

export async function portalOnly(req) {
  if (req.session?.kind !== 'portal') throw new HttpError(403, 'portal_session_required');
}

export default async function portalAuthRoutes(app, { db, config, services }) {
  const guard = createLoginGuard(db);
  const ttlMs = config.portalSessionHours * 3_600_000;
  const cookieOpts = { httpOnly: true, sameSite: 'strict', secure: config.publicUrl.startsWith('https://'), path: '/', maxAge: Math.floor(ttlMs / 1000) };

  async function clinicsOf(userId) {
    const { rows } = await db.query('select c.id, c.name, m.is_admin from clinic_members m join clinics c on c.id = m.clinic_id where m.user_id = $1 order by c.name', [userId]);
    return rows.map((r) => ({ id: r.id, name: r.name, isAdmin: r.is_admin }));
  }

  app.post('/v1/portal/login', {
    config: { rateLimit: { max: 10, timeWindow: '1 minute' } },
    schema: { body: { type: 'object', required: ['email', 'password'], properties: { email: { type: 'string' }, password: { type: 'string' }, code: { type: 'string' } } } },
  }, async (req, reply) => {
    const user = await db.one('select * from users where lower(email) = $1', [req.body.email.trim().toLowerCase()]);
    if (!user) {
      await dummyVerify(req.body.password);
      throw new HttpError(401, 'invalid_credentials');
    }
    if (guard.lockedUntil(user)) {
      await dummyVerify(req.body.password);
      throw new HttpError(423, 'account_locked');
    }
    if (!(await verifyPassword(req.body.password, user.password_hash)) || !isPortalRole(user)) {
      if (isPortalRole(user)) await guard.failed(user, req, 'password');
      throw new HttpError(401, 'invalid_credentials');
    }
    if (user.disabled_at) throw new HttpError(403, 'account_disabled');

    let scope = 'full';
    if (!user.totp_enabled) {
      scope = 'totp_setup';
    } else if (!req.body.code) {
      throw new HttpError(401, 'totp_required');
    } else {
      const counter = verifyTotp(openTotpSecret(services.secretbox, user.totp_secret, user.id), req.body.code, Date.now(), user.totp_last_counter);
      if (counter === false) {
        await guard.failed(user, req, 'totp');
        throw new HttpError(401, 'invalid_totp');
      }
      await db.query('update users set totp_last_counter = $2 where id = $1', [user.id, counter]);
    }
    await guard.succeeded(user);
    const token = await createSession(db, user.id, 'portal', req, { scope, ttlMs });
    reply.setCookie(PORTAL_COOKIE, token, cookieOpts);
    return { user: publicUser(user), totpSetupRequired: scope === 'totp_setup', clinics: await clinicsOf(user.id) };
  });

  app.post('/v1/portal/logout', { preHandler: app.authAnyScope }, async (req, reply) => {
    await db.query('delete from sessions where id = $1', [req.session.id]);
    reply.clearCookie(PORTAL_COOKIE, { path: '/' });
    return { ok: true };
  });

  app.get('/v1/portal/totp/setup', { preHandler: [app.authAnyScope, portalOnly] }, async (req) => {
    if (req.user.totp_enabled) throw new HttpError(400, 'totp_already_enabled');
    let secret = openTotpSecret(services.secretbox, req.user.totp_secret, req.user.id);
    if (!secret) {
      secret = newTotpSecret();
      await db.query('update users set totp_secret = $2 where id = $1', [req.user.id, sealTotpSecret(services.secretbox, secret, req.user.id)]);
    }
    return { secret, uri: totpUri(secret, req.user.email) };
  });

  app.post('/v1/portal/totp/enable', {
    config: { rateLimit: { max: 10, timeWindow: '1 minute' } },
    preHandler: [app.authAnyScope, portalOnly],
    schema: { body: { type: 'object', required: ['code'], properties: { code: { type: 'string' } } } },
  }, async (req) => {
    const secret = openTotpSecret(services.secretbox, req.user.totp_secret, req.user.id);
    const counter = secret ? verifyTotp(secret, req.body.code) : false;
    if (counter === false) throw new HttpError(400, 'invalid_totp');
    await db.query('update users set totp_enabled = true, totp_last_counter = $2 where id = $1', [req.user.id, counter]);
    await db.query("update sessions set scope = 'full' where id = $1", [req.session.id]);
    return { ok: true };
  });

  app.get('/v1/portal/me', { preHandler: [app.auth, portalOnly] }, async (req) => {
    return { user: publicUser(req.user), clinics: await clinicsOf(req.user.id) };
  });
}
