// The signed-in user's own account: profile, entitlements, health-data consent, data export, devices, account deletion.
import { HttpError, audit, publicUser } from '../http.js';
import { verifyPassword } from '../security.js';
import { deleteAccount } from '../services/accounts.js';
import { consentWithdrawn, deleteHealthData, giveConsent, withdrawConsent } from '../services/consent.js';
import { EXPORT_FORMATS, beginExport, exportFailed } from '../services/export.js';
import { createLoginGuard } from '../services/loginGuard.js';
import { entitlementFor } from '../services/plans.js';

export default async function meRoutes(app, { db, log }) {
  const guard = createLoginGuard(db);

  app.get('/v1/me', { preHandler: app.auth }, async (req) => {
    const ent = await entitlementFor(db, req.user.id);
    return { user: publicUser(req.user), ...ent };
  });

  app.patch('/v1/me', {
    preHandler: app.auth,
    schema: {
      body: {
        type: 'object',
        properties: {
          name: { type: 'string', maxLength: 100 },
          phone: { type: ['string', 'null'], maxLength: 40 },
          language: { type: 'string', enum: ['en', 'ar', 'ckb'] },
          diabetesType: { type: ['string', 'null'], maxLength: 40 },
          alertSettings: {
            type: 'object',
            additionalProperties: false,
            properties: {
              lowMgdl: { type: 'integer', minimum: 55, maximum: 100 },
              highMgdl: { type: 'integer', minimum: 0, maximum: 400 },
              urgentLowMgdl: { type: 'integer', minimum: 40, maximum: 70 },
            },
          },
        },
      },
    },
  }, async (req) => {
    const b = req.body;
    const health = 'diabetesType' in b || 'alertSettings' in b;
    const user = await db.one(
      `update users set
         name = coalesce($2, name), phone = case when $3::boolean then $4 else phone end,
         language = coalesce($5, language), diabetes_type = case when $6::boolean then $7 else diabetes_type end,
         alert_settings = coalesce($8, alert_settings)
       where id = $1 and not ($9::boolean and health_consent_withdrawn_at is not null) returning *`,
      [req.user.id, b.name ?? null, 'phone' in b, b.phone ?? null, b.language ?? null, 'diabetesType' in b, b.diabetesType ?? null, b.alertSettings ?? null, health],
    );
    if (!user) throw consentWithdrawn();
    return { user: publicUser(user) };
  });

  // GDPR Art. 7(3): withdrawing is as easy as giving, so it asks for no password. The account keeps working.
  app.post('/v1/me/consent/withdraw', { preHandler: app.auth }, async (req) => ({ user: publicUser(await withdrawConsent(db, req)) }));

  app.post('/v1/me/consent', {
    preHandler: app.auth,
    schema: {
      body: {
        type: 'object',
        required: ['version', 'healthData'],
        properties: { version: { type: 'string', minLength: 1, maxLength: 40 }, healthData: { const: true } },
      },
    },
  }, async (req) => ({ user: publicUser(await giveConsent(db, req, req.body.version)) }));

  app.delete('/v1/me/health-data', {
    preHandler: app.auth,
    config: { rateLimit: { max: 10, timeWindow: '1 minute' } },
    schema: { body: { type: 'object', required: ['password'], properties: { password: { type: 'string' } } } },
  }, async (req) => {
    await guard.confirmPassword(req, req.body.password);
    return { user: publicUser(await deleteHealthData(db, req)) };
  });

  // GDPR Art. 15 and 20: all of the person's data, whatever their plan's historyDays.
  app.get('/v1/me/export', {
    preHandler: app.auth,
    exposeHeadRoute: false, // a HEAD request would use up the hourly download
    schema: { querystring: { type: 'object', properties: { format: { type: 'string', enum: Object.keys(EXPORT_FORMATS), default: 'json' } } } },
  }, async (req, reply) => {
    const { format } = req.query;
    const { contentType, extension, stream } = EXPORT_FORMATS[format];
    await beginExport(db, req, format);
    const failed = () => exportFailed(db, req, format).catch((e) => log.warn({ err: e.message }, 'export failure not logged'));
    // The phone may already have disconnected while the limit was checked.
    if (reply.raw.destroyed) {
      await failed();
      return reply.hijack();
    }
    let sent = false;
    // An error before the first byte is answered with a normal 500, which finishes too.
    reply.raw.once('finish', () => { sent = reply.raw.statusCode === 200; });
    reply.raw.once('close', () => { if (!sent) failed(); });
    const day = new Date().toISOString().slice(0, 10);
    return reply
      .header('Content-Type', contentType)
      .header('Content-Disposition', `attachment; filename="glu-one-data-${day}.${extension}"`)
      .send(stream(db, req.user.id));
  });

  // App Store guideline 5.1.1(v): people can delete their account, and its data, from inside the app.
  app.delete('/v1/me', {
    preHandler: app.auth,
    schema: { body: { type: 'object', required: ['password'], properties: { password: { type: 'string' } } } },
  }, async (req) => {
    if (!(await verifyPassword(req.body.password, req.user.password_hash))) throw new HttpError(401, 'invalid_credentials');
    const id = req.user.id;
    await audit(db, req, 'account.delete', 'user', id);
    await deleteAccount(db, id);
    return { deleted: true };
  });

  app.post('/v1/devices', {
    preHandler: app.auth,
    schema: {
      body: {
        type: 'object',
        required: ['platform', 'pushToken'],
        properties: { platform: { type: 'string', enum: ['android', 'ios'] }, pushToken: { type: 'string', minLength: 10, maxLength: 4096 }, appVersion: { type: 'string', maxLength: 40 } },
      },
    },
  }, async (req) => {
    await db.query(
      `insert into devices (user_id, platform, push_token, app_version) values ($1, $2, $3, $4)
       on conflict (push_token) do update set user_id = excluded.user_id, platform = excluded.platform,
         app_version = excluded.app_version, last_seen_at = now()`,
      [req.user.id, req.body.platform, req.body.pushToken, req.body.appVersion || null],
    );
    return { ok: true };
  });

  app.post('/v1/devices/unregister', {
    preHandler: app.auth,
    schema: { body: { type: 'object', required: ['pushToken'], properties: { pushToken: { type: 'string' } } } },
  }, async (req) => {
    await db.query('delete from devices where user_id = $1 and push_token = $2', [req.user.id, req.body.pushToken]);
    return { ok: true };
  });
}
