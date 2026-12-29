// Sharing: patients invite family (followers) or a clinic with a one-time code; followers see readings and alerts.
import { HttpError, audit, msToDate } from '../http.js';
import { newInviteCode, normalizeInviteCode } from '../security.js';
import { assertHealthConsent } from '../services/consent.js';

const DAY = 86_400_000;

export default async function shareRoutes(app, { db, services }) {
  app.post('/v1/shares', {
    preHandler: app.auth,
    schema: { body: { type: 'object', required: ['kind'], properties: { kind: { type: 'string', enum: ['follower', 'clinic'] }, label: { type: 'string', maxLength: 60 }, alerts: { type: 'boolean' } } } },
  }, async (req, reply) => {
    const { features } = (await services.entitlementFor(req.user.id)).plan;
    if (req.body.kind === 'follower') {
      const n = await db.one("select count(*)::int as n from shares where owner_id = $1 and kind = 'follower' and status in ('pending', 'active')", [req.user.id]);
      if (n.n >= features.maxFollowers) throw new HttpError(402, 'follower_limit', `your plan allows ${features.maxFollowers} followers`);
    } else if (!features.clinicSharing) {
      throw new HttpError(402, 'plan_required');
    }
    // Expire this user's unused codes of the same kind so only the newest one works.
    await db.query("update shares set status = 'revoked', revoked_at = now(), invite_code = null where owner_id = $1 and kind = $2 and status = 'pending'", [req.user.id, req.body.kind]);
    let share;
    for (let i = 0; i < 5 && !share; i++) {
      share = await db.one(
        `insert into shares (owner_id, kind, invite_code, invite_expires_at, label, alerts)
         values ($1, $2, $3, now() + interval '7 days', $4, $5) on conflict (invite_code) do nothing returning *`,
        [req.user.id, req.body.kind, newInviteCode(), req.body.label || null, req.body.alerts !== false],
      );
    }
    reply.code(201);
    return { id: share.id, kind: share.kind, code: share.invite_code, expiresAt: share.invite_expires_at };
  });

  app.get('/v1/shares', { preHandler: app.auth }, async (req) => {
    const { rows } = await db.query(
      `select s.*, f.name as follower_name, f.email as follower_email, c.name as clinic_name
         from shares s left join users f on f.id = s.follower_id left join clinics c on c.id = s.clinic_id
        where s.owner_id = $1 and s.status in ('pending', 'active') order by s.created_at desc`,
      [req.user.id],
    );
    return {
      shares: rows.map((s) => ({
        id: s.id, kind: s.kind, status: s.status, label: s.label, alerts: s.alerts,
        code: s.status === 'pending' ? s.invite_code : null, expiresAt: s.status === 'pending' ? s.invite_expires_at : null,
        followerName: s.follower_name, followerEmail: s.follower_email, clinicName: s.clinic_name,
        acceptedAt: s.accepted_at,
      })),
    };
  });

  app.delete('/v1/shares/:id', { preHandler: app.auth }, async (req) => {
    const r = await db.query("update shares set status = 'revoked', revoked_at = now(), invite_code = null where id = $1 and owner_id = $2 and status <> 'revoked'", [req.params.id, req.user.id]);
    if (!r.rowCount) throw new HttpError(404, 'share_not_found');
    return { ok: true };
  });

  /** A family member enters the code to follow. Clinic codes are entered by doctors in the portal. */
  app.post('/v1/shares/accept', {
    preHandler: app.auth,
    config: { rateLimit: { max: 10, timeWindow: '1 minute' } },
    schema: { body: { type: 'object', required: ['code'], properties: { code: { type: 'string' } } } },
  }, async (req) => {
    const code = normalizeInviteCode(req.body.code);
    const s = await db.one("select * from shares where invite_code = $1 and status = 'pending' and invite_expires_at > now()", [code]);
    if (!s) throw new HttpError(404, 'invalid_code');
    if (s.kind !== 'follower') throw new HttpError(400, 'clinic_code', 'clinic codes are entered in the Glu-One portal');
    if (s.owner_id === req.user.id) throw new HttpError(400, 'own_code');
    const dup = await db.one("select 1 from shares where owner_id = $1 and follower_id = $2 and status = 'active'", [s.owner_id, req.user.id]);
    if (dup) {
      await db.query("update shares set status = 'revoked', revoked_at = now(), invite_code = null where id = $1", [s.id]);
      throw new HttpError(409, 'already_following');
    }
    await db.query("update shares set follower_id = $2, status = 'active', accepted_at = now(), invite_code = null where id = $1", [s.id, req.user.id]);
    const owner = await db.one('select name from users where id = $1', [s.owner_id]);
    return { shareId: s.id, ownerId: s.owner_id, name: owner.name };
  });

  app.get('/v1/following', { preHandler: app.auth }, async (req) => {
    const { rows } = await db.query(
      `select s.id as share_id, s.alerts, u.id as owner_id, u.name, u.health_consent_withdrawn_at is not null as paused, u.alert_settings,
              r.t, r.mgdl, r.trend
         from shares s join users u on u.id = s.owner_id
         left join lateral (select t, mgdl, trend from readings where user_id = u.id and mgdl is not null
                              and u.health_consent_withdrawn_at is null order by t desc limit 1) r on true
        where s.follower_id = $1 and s.kind = 'follower' and s.status = 'active' order by u.name`,
      [req.user.id],
    );
    return {
      following: rows.map((r) => ({
        shareId: r.share_id, ownerId: r.owner_id, name: r.name, alerts: r.alerts,
        // Paused: the patient withdrew consent to health data. Only the link itself is shown until they give it again.
        paused: r.paused,
        lowMgdl: (!r.paused && r.alert_settings?.lowMgdl) || 70, highMgdl: r.paused ? null : r.alert_settings?.highMgdl ?? null,
        latest: r.t ? { t: r.t.getTime(), mgdl: r.mgdl, trend: r.trend } : null,
      })),
    };
  });

  app.get('/v1/following/:ownerId/readings', { preHandler: app.auth }, async (req) => {
    const share = await db.one("select id from shares where owner_id = $1 and follower_id = $2 and kind = 'follower' and status = 'active'", [req.params.ownerId, req.user.id]);
    if (!share) throw new HttpError(404, 'share_not_found');
    await assertHealthConsent(db, req.params.ownerId);
    const to = req.query.to ? msToDate(req.query.to, 'to') : new Date();
    const from = req.query.from ? msToDate(req.query.from, 'from') : new Date(to - DAY);
    if (to - from > 7 * DAY) throw new HttpError(400, 'range_too_long', 'followers can read at most 7 days per request');
    const { rows } = await db.query('select t, mgdl, trend from readings where user_id = $1 and mgdl is not null and t between $2 and $3 order by t', [req.params.ownerId, from, to]);
    return { readings: rows.map((r) => ({ t: r.t.getTime(), mgdl: r.mgdl, trend: r.trend })) };
  });

  app.patch('/v1/following/:shareId', {
    preHandler: app.auth,
    schema: { body: { type: 'object', required: ['alerts'], properties: { alerts: { type: 'boolean' } } } },
  }, async (req) => {
    const r = await db.query("update shares set alerts = $3 where id = $1 and follower_id = $2 and status = 'active'", [req.params.shareId, req.user.id, req.body.alerts]);
    if (!r.rowCount) throw new HttpError(404, 'share_not_found');
    return { ok: true };
  });

  app.delete('/v1/following/:shareId', { preHandler: app.auth }, async (req) => {
    const r = await db.query("update shares set status = 'revoked', revoked_at = now() where id = $1 and follower_id = $2 and status = 'active'", [req.params.shareId, req.user.id]);
    if (!r.rowCount) throw new HttpError(404, 'share_not_found');
    await audit(db, req, 'share.unfollow', 'share', req.params.shareId);
    return { ok: true };
  });
}
