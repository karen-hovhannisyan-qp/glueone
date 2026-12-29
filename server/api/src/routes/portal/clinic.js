// Portal for doctors: patients who shared with the doctor's clinic, their glucose reports and meal journal.
// Every view of a patient's data is written to the audit log.
import { HttpError, audit, clampInt, msToDate } from '../../http.js';
import { normalizeInviteCode } from '../../security.js';
import { assertHealthConsent } from '../../services/consent.js';
import { agp, glucoseStats } from '../../services/stats.js';
import { portalOnly } from './auth.js';

const DAY = 86_400_000;

export default async function clinicRoutes(app, { db }) {
  const doctor = [app.auth, portalOnly, app.requireRole('clinician')];

  async function myClinicIds(userId) {
    return (await db.query('select clinic_id from clinic_members where user_id = $1', [userId])).rows.map((r) => r.clinic_id);
  }

  async function assertPatient(req) {
    const share = await db.one(
      `select s.id, s.clinic_id from shares s where s.owner_id = $1 and s.kind = 'clinic' and s.status = 'active'
          and s.clinic_id in (select clinic_id from clinic_members where user_id = $2) limit 1`,
      [req.params.id, req.user.id],
    );
    if (!share) throw new HttpError(404, 'patient_not_found');
    return share;
  }

  app.get('/v1/portal/patients', { preHandler: doctor }, async (req) => {
    const { rows } = await db.query(
      `select s.id as share_id, s.clinic_id, c.name as clinic_name, s.accepted_at,
              u.id, u.name, u.email, u.phone, u.diabetes_type, u.health_consent_withdrawn_at is not null as paused,
              r.t as last_t, r.mgdl as last_mgdl, r.trend as last_trend,
              agg.n, agg.mean, agg.in_range, agg.below, agg.very_low,
              sen.expires_at as sensor_expires
         from shares s
         join users u on u.id = s.owner_id
         join clinics c on c.id = s.clinic_id
         left join lateral (select t, mgdl, trend from readings where user_id = u.id and mgdl is not null order by t desc limit 1) r on true
         left join lateral (
           select count(*)::int as n, avg(mgdl) as mean,
                  avg((mgdl between 70 and 180)::int) * 100 as in_range,
                  avg((mgdl < 70)::int) * 100 as below, avg((mgdl < 54)::int) * 100 as very_low
             from readings where user_id = u.id and mgdl is not null and t > now() - interval '14 days') agg on true
         left join lateral (select expires_at from sensors where user_id = u.id and status = 'paired' order by paired_at desc limit 1) sen on true
        where s.kind = 'clinic' and s.status = 'active' and s.clinic_id in (select clinic_id from clinic_members where user_id = $1)
        order by u.name`,
      [req.user.id],
    );
    await audit(db, req, 'patients.list', 'clinic', null, { count: rows.length });
    return {
      // Consent withdrawn: the patient stays in the list, without any health data.
      patients: rows.map((p) => ({
        id: p.id, name: p.name, email: p.email, phone: p.phone, consentWithdrawn: p.paused, diabetesType: p.paused ? null : p.diabetes_type,
        clinicId: p.clinic_id, clinicName: p.clinic_name, sharedAt: p.accepted_at,
        latest: p.last_t && !p.paused ? { t: p.last_t.getTime(), mgdl: p.last_mgdl, trend: p.last_trend } : null,
        days14: p.n && !p.paused ? { readings: p.n, mean: Math.round(p.mean), inRange: Math.round(p.in_range), below: Math.round(p.below * 10) / 10, veryLow: Math.round(p.very_low * 10) / 10 } : null,
        sensorExpires: p.paused ? null : p.sensor_expires,
      })),
    };
  });

  /** A patient creates a clinic code in the app and gives it to the doctor, who enters it here. */
  app.post('/v1/portal/patients/link', {
    preHandler: doctor,
    config: { rateLimit: { max: 20, timeWindow: '1 minute' } },
    schema: { body: { type: 'object', required: ['code'], properties: { code: { type: 'string' }, clinicId: { type: 'string' } } } },
  }, async (req) => {
    const clinics = await myClinicIds(req.user.id);
    if (!clinics.length) throw new HttpError(400, 'no_clinic', 'your account is not a member of a clinic yet');
    const clinicId = req.body.clinicId || clinics[0];
    if (!clinics.includes(clinicId)) throw new HttpError(403, 'forbidden');
    const s = await db.one("select * from shares where invite_code = $1 and kind = 'clinic' and status = 'pending' and invite_expires_at > now()", [normalizeInviteCode(req.body.code)]);
    if (!s) throw new HttpError(404, 'invalid_code');
    await db.query("update shares set status = 'revoked', revoked_at = now() where owner_id = $1 and clinic_id = $2 and status = 'active'", [s.owner_id, clinicId]);
    await db.query("update shares set clinic_id = $2, status = 'active', accepted_at = now(), invite_code = null where id = $1", [s.id, clinicId]);
    const p = await db.one('select id, name from users where id = $1', [s.owner_id]);
    await audit(db, req, 'patient.link', 'user', p.id, { clinicId });
    return { patient: { id: p.id, name: p.name } };
  });

  app.delete('/v1/portal/patients/:id', { preHandler: doctor }, async (req) => {
    const share = await assertPatient(req);
    await db.query("update shares set status = 'revoked', revoked_at = now() where owner_id = $1 and clinic_id = $2 and kind = 'clinic' and status = 'active'", [req.params.id, share.clinic_id]);
    await audit(db, req, 'patient.unlink', 'user', req.params.id, { clinicId: share.clinic_id });
    return { ok: true };
  });

  app.get('/v1/portal/patients/:id/summary', { preHandler: doctor }, async (req) => {
    await assertPatient(req);
    await assertHealthConsent(db, req.params.id);
    const days = clampInt(req.query.days, 1, 90, 14);
    const tz = clampInt(req.query.tz, -14 * 60, 14 * 60, 180); // minutes east of UTC; Iraq is +180
    const to = new Date();
    const from = new Date(to.getTime() - days * DAY);
    const p = await db.one('select id, name, email, phone, diabetes_type, alert_settings, created_at from users where id = $1', [req.params.id]);
    const { rows } = await db.query('select t, mgdl from readings where user_id = $1 and mgdl is not null and t between $2 and $3 order by t', [p.id, from, to]);
    const expected = (days * DAY) / (3 * 60_000);

    // Per local day: mean and time in range, newest first.
    const byDay = new Map();
    for (const r of rows) {
      const key = new Date(r.t.getTime() + tz * 60_000).toISOString().slice(0, 10);
      if (!byDay.has(key)) byDay.set(key, []);
      byDay.get(key).push(r);
    }
    const daily = [...byDay.entries()].sort((a, b) => (a[0] < b[0] ? 1 : -1)).map(([date, pts]) => {
      // Only the part of the day inside the period counts (today so far, the first day from `from`).
      const dayStart = Date.parse(`${date}T00:00:00Z`) - tz * 60_000;
      const span = Math.min(dayStart + DAY, to.getTime()) - Math.max(dayStart, from.getTime());
      const s = glucoseStats(pts, Math.max(1, span / (3 * 60_000)));
      return { date, mean: s.mean, inRange: Math.round(s.timeInRanges.inRange), below: Math.round((s.timeInRanges.low + s.timeInRanges.veryLow) * 10) / 10, coverage: s.coverage };
    });
    const sensor = await db.one("select serial, paired_at, expires_at, ssn_status from sensors where user_id = $1 and status = 'paired' order by paired_at desc limit 1", [p.id]);
    const meals = await db.one("select count(*)::int as n from journal where user_id = $1 and kind = 'meal' and not deleted and t between $2 and $3", [p.id, from, to]);
    await audit(db, req, 'patient.view', 'user', p.id, { days });
    return {
      patient: { id: p.id, name: p.name, email: p.email, phone: p.phone, diabetesType: p.diabetes_type, alertSettings: p.alert_settings, since: p.created_at },
      period: { from: from.getTime(), to: to.getTime(), days },
      stats: glucoseStats(rows, expected),
      agp: agp(rows, tz),
      daily,
      sensor: sensor ? { serial: sensor.serial, pairedAt: sensor.paired_at, expiresAt: sensor.expires_at, ssnStatus: sensor.ssn_status } : null,
      mealsLogged: meals.n,
    };
  });

  app.get('/v1/portal/patients/:id/readings', { preHandler: doctor }, async (req) => {
    await assertPatient(req);
    await assertHealthConsent(db, req.params.id);
    const to = req.query.to ? msToDate(req.query.to, 'to') : new Date();
    const from = req.query.from ? msToDate(req.query.from, 'from') : new Date(to.getTime() - DAY);
    if (to - from > 3 * DAY) throw new HttpError(400, 'range_too_long', 'at most 3 days per request');
    const { rows } = await db.query('select t, mgdl from readings where user_id = $1 and mgdl is not null and t between $2 and $3 order by t', [req.params.id, from, to]);
    const journal = (await db.query("select kind, t, title, meal_type, carbs, minutes from journal where user_id = $1 and not deleted and t between $2 and $3 order by t", [req.params.id, from, to])).rows;
    await audit(db, req, 'patient.readings', 'user', req.params.id, { from: from.getTime(), to: to.getTime() });
    return {
      readings: rows.map((r) => ({ t: r.t.getTime(), mgdl: r.mgdl })),
      journal: journal.map((j) => ({ kind: j.kind, t: j.t.getTime(), title: j.title, mealType: j.meal_type, carbs: j.carbs, minutes: j.minutes })),
    };
  });
}
