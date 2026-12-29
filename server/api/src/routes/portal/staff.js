// Portal for the Glu-One team (roles support and admin): users, sensor stock, clinics, subscriptions, plans, audit.
// Staff see account, sensor and subscription data, never glucose readings. Readings are visible only to doctors
// of a clinic the patient chose to share with.
import { randomBytes } from 'node:crypto';

import { EMAIL_RE, HttpError, SERIAL_RE, audit, clampInt, publicUser } from '../../http.js';
import { hashPassword, newNumericCode, sha256 } from '../../security.js';
import { deleteAccount } from '../../services/accounts.js';
import { t } from '../../services/i18n.js';
import { entitlementFor, publicSubscription } from '../../services/plans.js';
import { portalOnly } from './auth.js';

const PAGE = 50;

function tempPassword() {
  return randomBytes(9).toString('base64url');
}

/** Diabetes type and alert thresholds are health data: not shown after the person withdrew consent. */
function staffView(u) {
  const user = { ...publicUser(u), disabled: !!u.disabled_at };
  return u.health_consent_withdrawn_at ? { ...user, diabetesType: null, alertSettings: {} } : user;
}

export default async function staffRoutes(app, { db, config, services }) {
  const staff = [app.auth, portalOnly, app.requireRole('support', 'admin')];
  const admin = [app.auth, portalOnly, app.requireRole('admin')];

  app.get('/v1/portal/stats', { preHandler: staff }, async () => {
    const one = async (sql) => (await db.one(sql)).n;
    return {
      users: await one("select count(*)::int as n from users where role = 'user'"),
      newUsers7d: await one("select count(*)::int as n from users where role = 'user' and created_at > now() - interval '7 days'"),
      activeSensors: await one("select count(*)::int as n from sensors where status = 'paired' and (expires_at is null or expires_at > now())"),
      inStock: await one("select count(*)::int as n from sensors where status in ('in_stock', 'assigned')"),
      pairedToday: await one("select count(*)::int as n from sensors where paired_at > date_trunc('day', now())"),
      ssnFailures7d: await one("select count(*)::int as n from ssn_log where not ok and at > now() - interval '7 days'"),
      ssnPending: await one("select count(*)::int as n from sensors where status = 'paired' and ssn_status = 'pending' and paired_at < now() - interval '15 minutes'"),
      activeSubscriptions: await one("select count(*)::int as n from subscriptions where status in ('active', 'grace') and (expires_at is null or expires_at > now())"),
      clinics: await one('select count(*)::int as n from clinics'),
      uploading24h: await one("select count(distinct user_id)::int as n from readings where t > now() - interval '24 hours'"),
    };
  });

  // ---------------------------------------------------------------- users

  app.get('/v1/portal/users', { preHandler: staff }, async (req) => {
    const page = clampInt(req.query.page, 0, 10_000, 0);
    const q = String(req.query.q || '').trim().toLowerCase();
    const role = ['user', 'clinician', 'support', 'admin'].includes(req.query.role) ? req.query.role : null;
    const { rows } = await db.query(
      `select u.id, u.email, u.name, u.role, u.language, u.created_at, u.last_login_at, u.disabled_at,
              (select max(t) from readings r where r.user_id = u.id) as last_upload,
              (select serial from sensors s where s.user_id = u.id and s.status = 'paired' order by paired_at desc limit 1) as sensor
         from users u
        where ($1 = '' or lower(u.email) like '%' || $1 || '%' or lower(u.name) like '%' || $1 || '%' or u.phone like '%' || $1 || '%')
          and ($2::text is null or u.role = $2)
        order by u.created_at desc limit ${PAGE + 1} offset $3`,
      [q, role, page * PAGE],
    );
    return {
      users: rows.slice(0, PAGE).map((u) => ({ id: u.id, email: u.email, name: u.name, role: u.role, language: u.language, createdAt: u.created_at, lastLoginAt: u.last_login_at, disabled: !!u.disabled_at, lastUpload: u.last_upload, activeSensor: u.sensor })),
      hasMore: rows.length > PAGE,
    };
  });

  app.get('/v1/portal/users/:id', { preHandler: staff }, async (req) => {
    const u = await db.one('select * from users where id = $1', [req.params.id]);
    if (!u) throw new HttpError(404, 'user_not_found');
    const sensors = (await db.query('select serial, status, paired_at, expires_at, ended_at, end_reason, ssn_status from sensors where user_id = $1 order by paired_at desc nulls last limit 20', [u.id])).rows;
    const devices = (await db.query('select platform, app_version, last_seen_at from devices where user_id = $1 order by last_seen_at desc', [u.id])).rows;
    const subs = (await db.query('select * from subscriptions where user_id = $1 order by updated_at desc', [u.id])).rows;
    const shares = (await db.query(
      `select s.id, s.kind, s.status, s.accepted_at, c.name as clinic_name, f.email as follower_email
         from shares s left join clinics c on c.id = s.clinic_id left join users f on f.id = s.follower_id
        where s.owner_id = $1 and s.status = 'active'`, [u.id])).rows;
    const sync = await db.one('select max(t) as last_upload, count(*)::int as readings_7d from readings where user_id = $1 and t > now() - interval \'7 days\'', [u.id]);
    await audit(db, req, 'user.view', 'user', u.id);
    return {
      user: { ...staffView(u), lastLoginAt: u.last_login_at, consentVersion: u.consent_version, consentAt: u.consent_at },
      entitlement: await entitlementFor(db, u.id),
      sensors: sensors.map((s) => ({ serial: s.serial, status: s.status, pairedAt: s.paired_at, expiresAt: s.expires_at, endedAt: s.ended_at, endReason: s.end_reason, ssnStatus: s.ssn_status })),
      devices: devices.map((d) => ({ platform: d.platform, appVersion: d.app_version, lastSeenAt: d.last_seen_at })),
      subscriptions: subs.map(publicSubscription),
      shares: shares.map((s) => ({ id: s.id, kind: s.kind, clinicName: s.clinic_name, followerEmail: s.follower_email, acceptedAt: s.accepted_at })),
      sync: { lastUpload: sync.last_upload, readings7d: sync.readings_7d },
    };
  });

  app.patch('/v1/portal/users/:id', {
    preHandler: staff,
    schema: { body: { type: 'object', properties: { disabled: { type: 'boolean' }, role: { type: 'string', enum: ['user', 'clinician', 'support', 'admin'] } } } },
  }, async (req) => {
    if (req.body.role && req.user.role !== 'admin') throw new HttpError(403, 'admin_only');
    if (req.params.id === req.user.id) throw new HttpError(400, 'cannot_change_self');
    const u = await db.one(
      `update users set disabled_at = case when $2::boolean is null then disabled_at when $2 then coalesce(disabled_at, now()) else null end,
         role = coalesce($3, role) where id = $1 returning *`,
      [req.params.id, req.body.disabled ?? null, req.body.role ?? null],
    );
    if (!u) throw new HttpError(404, 'user_not_found');
    if (req.body.disabled) await db.query('delete from sessions where user_id = $1', [u.id]);
    await audit(db, req, 'user.update', 'user', u.id, req.body);
    return { user: staffView(u) };
  });

  // For deletion requests that arrive by email (people who can no longer sign in). Administrators only, and the
  // account's email must be typed again. Team accounts are disabled instead, so the audit trail keeps its actors.
  app.delete('/v1/portal/users/:id', {
    preHandler: admin,
    schema: { body: { type: 'object', required: ['confirmEmail'], properties: { confirmEmail: { type: 'string' } } } },
  }, async (req) => {
    if (req.params.id === req.user.id) throw new HttpError(400, 'cannot_change_self');
    const u = await db.one('select id, email, role from users where id = $1', [req.params.id]);
    if (!u) throw new HttpError(404, 'user_not_found');
    if (u.role === 'support' || u.role === 'admin') throw new HttpError(400, 'cannot_delete_staff');
    if (req.body.confirmEmail.trim().toLowerCase() !== u.email.toLowerCase()) throw new HttpError(400, 'confirm_email_mismatch');
    await audit(db, req, 'user.delete', 'user', u.id);
    await deleteAccount(db, u.id);
    return { deleted: true };
  });

  app.post('/v1/portal/users/:id/password-reset', { preHandler: staff }, async (req) => {
    const u = await db.one('select id, email, language from users where id = $1', [req.params.id]);
    if (!u) throw new HttpError(404, 'user_not_found');
    const code = newNumericCode();
    await db.query(
      `insert into password_resets (user_id, code_hash, expires_at) values ($1, $2, now() + interval '30 minutes')
       on conflict (user_id) do update set code_hash = excluded.code_hash, expires_at = excluded.expires_at, attempts = 0`,
      [u.id, sha256(`${u.id}:${code}`)],
    );
    await services.mailer.send(u.email, t(u.language, 'reset_subject'), t(u.language, 'reset_body', { code }));
    await audit(db, req, 'user.password_reset_sent', 'user', u.id);
    return { ok: true };
  });

  async function createPortalUser(req, { email, name, role, language }) {
    const e = String(email).trim().toLowerCase();
    if (!EMAIL_RE.test(e)) throw new HttpError(400, 'invalid_email');
    if (await db.one('select 1 from users where lower(email) = $1', [e])) throw new HttpError(409, 'email_taken');
    const password = tempPassword();
    const user = await db.one(
      `insert into users (email, password_hash, name, role, language, must_change_password) values ($1, $2, $3, $4, $5, true) returning *`,
      [e, await hashPassword(password), name || '', role, language || 'en'],
    );
    await services.mailer.send(e, t(user.language, 'invite_subject'), t(user.language, 'invite_body', { url: `${config.publicUrl}/portal/`, email: e, password }));
    await audit(db, req, 'user.create', 'user', user.id, { role });
    return { user, password };
  }

  app.post('/v1/portal/staff', {
    preHandler: admin,
    schema: { body: { type: 'object', required: ['email', 'role'], properties: { email: { type: 'string' }, name: { type: 'string' }, role: { type: 'string', enum: ['support', 'admin', 'clinician'] }, language: { type: 'string', enum: ['en', 'ar', 'ckb'] } } } },
  }, async (req, reply) => {
    const { user, password } = await createPortalUser(req, req.body);
    reply.code(201);
    return { user: publicUser(user), temporaryPassword: password };
  });

  // ---------------------------------------------------------------- sensor stock

  app.get('/v1/portal/sensors', { preHandler: staff }, async (req) => {
    const page = clampInt(req.query.page, 0, 10_000, 0);
    const status = ['in_stock', 'assigned', 'paired', 'ended', 'blocked'].includes(req.query.status) ? req.query.status : null;
    const q = String(req.query.q || '').trim();
    const { rows } = await db.query(
      `select s.*, u.email as user_email, a.email as assigned_email, c.name as clinic_name
         from sensors s left join users u on u.id = s.user_id left join users a on a.id = s.assigned_user_id left join clinics c on c.id = s.assigned_clinic_id
        where ($1::text is null or s.status = $1) and ($2 = '' or s.serial like $2 || '%' or s.batch = $2)
        order by s.updated_at desc limit ${PAGE + 1} offset $3`,
      [status, q, page * PAGE],
    );
    const counts = (await db.query('select status, count(*)::int as n from sensors group by status')).rows;
    return {
      sensors: rows.slice(0, PAGE).map((s) => ({
        serial: s.serial, batch: s.batch, status: s.status, userEmail: s.user_email, assignedEmail: s.assigned_email, clinicName: s.clinic_name,
        pairedAt: s.paired_at, expiresAt: s.expires_at, endedAt: s.ended_at, endReason: s.end_reason, ssnStatus: s.ssn_status, notes: s.notes, updatedAt: s.updated_at,
      })),
      counts: Object.fromEntries(counts.map((c) => [c.status, c.n])),
      hasMore: rows.length > PAGE,
    };
  });

  app.get('/v1/portal/sensors/:serial', { preHandler: staff }, async (req) => {
    const s = await db.one('select s.*, u.email as user_email from sensors s left join users u on u.id = s.user_id where s.serial = $1', [req.params.serial]);
    if (!s) throw new HttpError(404, 'sensor_not_found');
    const log = (await db.query('select at, op, ok, detail from ssn_log where serial = $1 order by at desc limit 50', [s.serial])).rows;
    const history = (await db.query("select at, action, actor_role, meta from audit_log where target_type = 'sensor' and target_id = $1 order by at desc limit 50", [s.serial])).rows;
    return {
      sensor: { serial: s.serial, batch: s.batch, status: s.status, userEmail: s.user_email, pairedAt: s.paired_at, expiresAt: s.expires_at, endedAt: s.ended_at, endReason: s.end_reason, ssnStatus: s.ssn_status, ssnCheckedAt: s.ssn_checked_at, notes: s.notes, createdAt: s.created_at },
      ssnLog: log.map((l) => ({ at: l.at, op: l.op, ok: l.ok, detail: l.detail })),
      history: history.map((h) => ({ at: h.at, action: h.action, role: h.actor_role, meta: h.meta })),
    };
  });

  app.post('/v1/portal/sensors/import', {
    preHandler: staff,
    bodyLimit: 5 * 1024 * 1024,
    schema: { body: { type: 'object', required: ['rows'], properties: { rows: { type: 'array', maxItems: 50_000, items: { type: 'object', required: ['serial'], properties: { serial: { type: 'string' }, batch: { type: 'string' }, notes: { type: 'string' } } } } } } },
  }, async (req) => {
    const invalid = [];
    const serials = [], batches = [], notes = [];
    const seen = new Set();
    for (const r of req.body.rows) {
      const s = String(r.serial).trim().replace(/^a4/i, '').replace(/\s/g, '');
      // Accept the 10-digit serial or the 12-character box code (a4 + serial).
      if (!SERIAL_RE.test(s)) { invalid.push(r.serial); continue; }
      if (seen.has(s)) continue;
      seen.add(s);
      serials.push(s); batches.push(r.batch || null); notes.push(r.notes || null);
    }
    const res = await db.query(
      `insert into sensors (serial, batch, notes) select * from unnest($1::text[], $2::text[], $3::text[]) on conflict (serial) do nothing`,
      [serials, batches, notes],
    );
    await audit(db, req, 'sensors.import', 'sensor_batch', batches[0] || null, { added: res.rowCount, skipped: serials.length - res.rowCount, invalid: invalid.length });
    return { added: res.rowCount, skipped: serials.length - res.rowCount, invalid: invalid.slice(0, 100) };
  });

  app.patch('/v1/portal/sensors/:serial', {
    preHandler: staff,
    schema: {
      body: {
        type: 'object',
        properties: {
          status: { type: 'string', enum: ['in_stock', 'assigned', 'blocked'] },
          assignedEmail: { type: ['string', 'null'] },
          assignedClinicId: { type: ['string', 'null'] },
          notes: { type: ['string', 'null'], maxLength: 500 },
        },
      },
    },
  }, async (req) => {
    const s = await db.one('select * from sensors where serial = $1', [req.params.serial]);
    if (!s) throw new HttpError(404, 'sensor_not_found');
    if (req.body.status && req.body.status !== 'blocked' && ['paired', 'ended'].includes(s.status)) throw new HttpError(409, 'sensor_in_use');
    let assignedUser = s.assigned_user_id;
    if ('assignedEmail' in req.body) {
      if (req.body.assignedEmail) {
        const u = await db.one('select id from users where lower(email) = $1', [req.body.assignedEmail.trim().toLowerCase()]);
        if (!u) throw new HttpError(404, 'user_not_found');
        assignedUser = u.id;
      } else assignedUser = null;
    }
    const status = req.body.status || (assignedUser && s.status === 'in_stock' ? 'assigned' : s.status);
    const updated = await db.one(
      `update sensors set status = $2, assigned_user_id = $3, assigned_clinic_id = case when $4::boolean then $5::uuid else assigned_clinic_id end,
         notes = case when $6::boolean then $7 else notes end, updated_at = now() where id = $1 returning *`,
      [s.id, status, assignedUser, 'assignedClinicId' in req.body, req.body.assignedClinicId || null, 'notes' in req.body, req.body.notes ?? null],
    );
    await audit(db, req, 'sensor.update', 'sensor', s.serial, req.body);
    return { sensor: { serial: updated.serial, status: updated.status } };
  });

  // ---------------------------------------------------------------- clinics

  app.get('/v1/portal/clinics', { preHandler: staff }, async () => {
    const { rows } = await db.query(
      `select c.*, (select count(*)::int from clinic_members m where m.clinic_id = c.id) as members,
              (select count(*)::int from shares s where s.clinic_id = c.id and s.status = 'active') as patients
         from clinics c order by c.name`,
    );
    return { clinics: rows.map((c) => ({ id: c.id, name: c.name, city: c.city, phone: c.phone, members: c.members, patients: c.patients, createdAt: c.created_at })) };
  });

  app.post('/v1/portal/clinics', {
    preHandler: staff,
    schema: { body: { type: 'object', required: ['name'], properties: { name: { type: 'string', minLength: 2, maxLength: 120 }, city: { type: 'string', maxLength: 80 }, phone: { type: 'string', maxLength: 40 } } } },
  }, async (req, reply) => {
    const c = await db.one('insert into clinics (name, city, phone) values ($1, $2, $3) returning *', [req.body.name.trim(), req.body.city || null, req.body.phone || null]);
    await audit(db, req, 'clinic.create', 'clinic', c.id, { name: c.name });
    reply.code(201);
    return { clinic: { id: c.id, name: c.name, city: c.city, phone: c.phone } };
  });

  app.get('/v1/portal/clinics/:id', { preHandler: staff }, async (req) => {
    const c = await db.one('select * from clinics where id = $1', [req.params.id]);
    if (!c) throw new HttpError(404, 'clinic_not_found');
    const members = (await db.query('select u.id, u.email, u.name, u.last_login_at, u.totp_enabled, m.is_admin from clinic_members m join users u on u.id = m.user_id where m.clinic_id = $1 order by u.name', [c.id])).rows;
    const patients = await db.one("select count(*)::int as n from shares where clinic_id = $1 and status = 'active'", [c.id]);
    return {
      clinic: { id: c.id, name: c.name, city: c.city, phone: c.phone, createdAt: c.created_at, patients: patients.n },
      members: members.map((m) => ({ id: m.id, email: m.email, name: m.name, isAdmin: m.is_admin, lastLoginAt: m.last_login_at, totpEnabled: m.totp_enabled })),
    };
  });

  app.post('/v1/portal/clinics/:id/members', {
    preHandler: staff,
    schema: { body: { type: 'object', required: ['email'], properties: { email: { type: 'string' }, name: { type: 'string' }, isAdmin: { type: 'boolean' }, language: { type: 'string', enum: ['en', 'ar', 'ckb'] } } } },
  }, async (req, reply) => {
    const c = await db.one('select id from clinics where id = $1', [req.params.id]);
    if (!c) throw new HttpError(404, 'clinic_not_found');
    let user = await db.one('select * from users where lower(email) = $1', [req.body.email.trim().toLowerCase()]);
    let temporaryPassword = null;
    if (!user) {
      const created = await createPortalUser(req, { ...req.body, role: 'clinician' });
      user = created.user;
      temporaryPassword = created.password;
    } else if (user.role !== 'clinician') {
      throw new HttpError(409, 'not_a_clinician', 'this email belongs to an account that is not a doctor account');
    }
    await db.query('insert into clinic_members (clinic_id, user_id, is_admin) values ($1, $2, $3) on conflict (clinic_id, user_id) do update set is_admin = excluded.is_admin', [c.id, user.id, req.body.isAdmin === true]);
    await audit(db, req, 'clinic.member_add', 'clinic', c.id, { userId: user.id });
    reply.code(201);
    return { member: { id: user.id, email: user.email, name: user.name }, temporaryPassword };
  });

  app.delete('/v1/portal/clinics/:id/members/:userId', { preHandler: staff }, async (req) => {
    await db.query('delete from clinic_members where clinic_id = $1 and user_id = $2', [req.params.id, req.params.userId]);
    await audit(db, req, 'clinic.member_remove', 'clinic', req.params.id, { userId: req.params.userId });
    return { ok: true };
  });

  // ---------------------------------------------------------------- subscriptions and plans

  app.get('/v1/portal/subscriptions', { preHandler: staff }, async (req) => {
    const page = clampInt(req.query.page, 0, 10_000, 0);
    const status = ['active', 'grace', 'expired', 'revoked'].includes(req.query.status) ? req.query.status : null;
    const { rows } = await db.query(
      `select s.*, u.email from subscriptions s left join users u on u.id = s.user_id
        where ($1::text is null or s.status = $1) order by s.updated_at desc limit ${PAGE + 1} offset $2`,
      [status, page * PAGE],
    );
    return { subscriptions: rows.slice(0, PAGE).map((s) => ({ ...publicSubscription(s), email: s.email })), hasMore: rows.length > PAGE };
  });

  app.post('/v1/portal/users/:id/grant', {
    preHandler: staff,
    schema: { body: { type: 'object', required: ['planId', 'days'], properties: { planId: { type: 'string' }, days: { type: 'integer', minimum: 1, maximum: 3660 }, note: { type: 'string', maxLength: 200 } } } },
  }, async (req) => {
    const plan = await db.one('select id from plans where id = $1', [req.body.planId]);
    if (!plan) throw new HttpError(404, 'plan_not_found');
    const u = await db.one('select id from users where id = $1', [req.params.id]);
    if (!u) throw new HttpError(404, 'user_not_found');
    const s = await db.one(
      `insert into subscriptions (user_id, platform, plan_id, external_id, status, expires_at, raw)
       values ($1, 'manual', $2, $3, 'active', now() + ($4 || ' days')::interval, $5) returning *`,
      [u.id, plan.id, `manual:${randomBytes(8).toString('hex')}`, String(req.body.days), { grantedBy: req.user.id, note: req.body.note || null }],
    );
    await audit(db, req, 'subscription.grant', 'user', u.id, { planId: plan.id, days: req.body.days });
    return { subscription: publicSubscription(s) };
  });

  app.post('/v1/portal/subscriptions/:id/revoke', { preHandler: staff }, async (req) => {
    const r = await db.query("update subscriptions set status = 'revoked', updated_at = now() where id = $1 and platform = 'manual' returning user_id", [req.params.id]);
    if (!r.rowCount) throw new HttpError(404, 'subscription_not_found', 'only manually granted plans can be revoked here; store subscriptions are managed by Apple and Google');
    await audit(db, req, 'subscription.revoke', 'subscription', req.params.id);
    return { ok: true };
  });

  app.get('/v1/portal/plans', { preHandler: staff }, async () => {
    const { rows } = await db.query('select * from plans order by sort');
    return { plans: rows.map((p) => ({ id: p.id, name: p.name, features: p.features, appleProductIds: p.apple_product_ids, googleProductIds: p.google_product_ids })) };
  });

  app.put('/v1/portal/plans/:id', {
    preHandler: admin,
    schema: {
      body: {
        type: 'object',
        required: ['name', 'features'],
        properties: {
          name: { type: 'string', minLength: 1, maxLength: 60 },
          features: {
            type: 'object',
            required: ['maxFollowers', 'historyDays'],
            properties: { maxFollowers: { type: 'integer', minimum: 0, maximum: 100 }, historyDays: { type: 'integer', minimum: 7, maximum: 3650 }, clinicSharing: { type: 'boolean' }, cloudBackup: { type: 'boolean' } },
          },
          appleProductIds: { type: 'array', items: { type: 'string' } },
          googleProductIds: { type: 'array', items: { type: 'string' } },
        },
      },
    },
  }, async (req) => {
    const p = await db.one(
      `update plans set name = $2, features = $3, apple_product_ids = coalesce($4, apple_product_ids), google_product_ids = coalesce($5, google_product_ids)
        where id = $1 returning *`,
      [req.params.id, req.body.name, req.body.features, req.body.appleProductIds ?? null, req.body.googleProductIds ?? null],
    );
    if (!p) throw new HttpError(404, 'plan_not_found');
    await audit(db, req, 'plan.update', 'plan', p.id, req.body);
    return { plan: { id: p.id, name: p.name, features: p.features, appleProductIds: p.apple_product_ids, googleProductIds: p.google_product_ids } };
  });

  app.get('/v1/portal/audit', { preHandler: admin }, async (req) => {
    const page = clampInt(req.query.page, 0, 10_000, 0);
    const action = String(req.query.action || '');
    const { rows } = await db.query(
      `select a.*, u.email as actor_email from audit_log a left join users u on u.id = a.actor_id
        where ($1 = '' or a.action like $1 || '%') order by a.at desc limit ${PAGE + 1} offset $2`,
      [action, page * PAGE],
    );
    return { entries: rows.slice(0, PAGE).map((a) => ({ at: a.at, actorEmail: a.actor_email, actorRole: a.actor_role, action: a.action, targetType: a.target_type, targetId: a.target_id, ip: a.ip, meta: a.meta })), hasMore: rows.length > PAGE };
  });
}
