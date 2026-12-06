// Demo data for trying the portal and the app: staff, a clinic with a doctor, patients with 14 days of simulated
// readings (the app's demo glucose model), sensor stock and a subscription. Used by `npm run seed:demo` and, with
// SEED_DEMO_ON_EMPTY=true, by the server itself on its first start (local preview, staging). Never for production.
import { createSecretbox, hashPassword, sealTotpSecret } from '../security.js';
import { glucoseAt, mealsFor } from './demoModel.js';

const MIN = 60_000, STEP = 3 * MIN, DAY = 86_400_000;
export const DEMO_PASSWORD = 'demo-password';
export const DEMO_TOTP = 'JBSWY3DPEHPK3PXP'; // authenticator secret for every demo portal account

export const DEMO_ACCOUNTS = {
  portal: ['admin@gluone.demo', 'support@gluone.demo', 'doctor@gluone.demo'],
  app: ['zainab@gluone.demo', 'ahmed@gluone.demo', 'shilan@gluone.demo', 'mustafa@gluone.demo', 'mum@gluone.demo'],
};

/** Fills an EMPTY database. Returns false if it already has users. */
export async function seedDemo(db, config) {
  if ((await db.one('select count(*)::int as n from users')).n > 0) return false;
  const secretbox = createSecretbox(config.sensorKeySecret);
  const TOTP = DEMO_TOTP;
  const pw = await hashPassword(DEMO_PASSWORD);
  async function user(email, name, role, extra = {}) {
    const u = await db.one(
      `insert into users (email, password_hash, name, role, language, totp_enabled, diabetes_type, alert_settings, consent_version, consent_at)
       values ($1, $2, $3, $4, $5, $6, $7, $8, '2026-11', now()) returning *`,
      [email, pw, name, role, extra.language || 'en', role !== 'user', extra.diabetesType || null, extra.alerts || {}],
    );
    if (role !== 'user') await db.query('update users set totp_secret = $2 where id = $1', [u.id, sealTotpSecret(secretbox, TOTP, u.id)]);
    return u;
  }

  await user('admin@gluone.demo', 'Rana (admin)', 'admin');
  await user('support@gluone.demo', 'Omar (support)', 'support');
  const clinic = await db.one("insert into clinics (name, city, phone) values ('Baghdad Diabetes Centre', 'Baghdad', '+964 770 000 0000') returning *");
  const clinic2 = await db.one("insert into clinics (name, city) values ('Erbil Endocrine Clinic', 'Erbil') returning *");
  const doctor = await user('doctor@gluone.demo', 'Dr Hiba Al-Saadi', 'clinician', { language: 'ar' });
  await db.query('insert into clinic_members (clinic_id, user_id, is_admin) values ($1, $2, true)', [clinic.id, doctor.id]);

  const patients = [
    { email: 'zainab@gluone.demo', name: 'Zainab Kareem', type: 'type2', base: 104, meal: 1.0, lowDay: 0 },
    { email: 'ahmed@gluone.demo', name: 'Ahmed Jasim', type: 'type1', base: 128, meal: 1.35, lowDay: 2 },
    { email: 'shilan@gluone.demo', name: 'Shilan Aziz', type: 'type2', base: 98, meal: 0.75, lowDay: 4, language: 'ckb' },
    { email: 'mustafa@gluone.demo', name: 'Mustafa Hadi', type: 'prediabetes', base: 96, meal: 0.6, lowDay: 1, language: 'ar' },
  ];
  const now = Math.floor(Date.now() / STEP) * STEP;
  let serialN = 5221042000;
  for (const [i, p] of patients.entries()) {
    const u = await user(p.email, p.name, 'user', { diabetesType: p.type, language: p.language, alerts: { lowMgdl: 70, highMgdl: 250 } });
    const serial = String(serialN++);
    const pairedAt = now - (9 - i * 2) * DAY - 5 * 3_600_000;
    await db.query(
      "insert into sensors (serial, batch, status, user_id, ssn, ssn_status, paired_at, expires_at, ssn_checked_at) values ($1, 'B-2026-10', 'paired', $2, '23C3147590030124000J3', 'verified', $3, $4, $3)",
      [serial, u.id, new Date(pairedAt), new Date(pairedAt + 7695 * STEP)],
    );
    const ids = [], ts = [], vs = [];
    for (let t = now - 14 * DAY, k = 0; t <= now; t += STEP, k++) {
      if (i === 1 && t > now - 3 * DAY - 2 * 3_600_000 && t < now - 3 * DAY) continue; // a 2-hour gap for one patient
      ids.push(k); ts.push(new Date(t)); vs.push(glucoseAt(t, p));
    }
    await db.query(
      `insert into readings (user_id, sensor_serial, glucose_id, t, mgdl) select $1, $2, * from unnest($3::int[], $4::timestamptz[], $5::smallint[])`,
      [u.id, serial, ids, ts, vs],
    );
    for (let d = 0; d < 14; d++) {
      const day = new Date(now - d * DAY);
      for (const [mt, type] of mealsFor(day)) {
        if (mt > now) continue;
        // The meal type is what the portal names (in the doctor's language); the title is the person's own description.
        await db.query("insert into journal (id, user_id, kind, t, title, meal_type, carbs) values (gen_random_uuid(), $1, 'meal', $2, $3, $4, $5)",
          [u.id, new Date(mt), '', type, [45, 70, 60][type]]);
      }
    }
    if (i < 3) await db.query("insert into shares (owner_id, kind, clinic_id, status, accepted_at) values ($1, 'clinic', $2, 'active', now() - interval '20 days')", [u.id, clinic.id]);
    if (i === 0) {
      const mum = await user('mum@gluone.demo', 'Um Zainab', 'user', { language: 'ar' });
      await db.query("insert into shares (owner_id, kind, follower_id, label, status, accepted_at) values ($1, 'follower', $2, 'Mum', 'active', now() - interval '30 days')", [u.id, mum.id]);
      await db.query("insert into subscriptions (user_id, platform, plan_id, product_id, external_id, status, expires_at, auto_renew, environment) values ($1, 'apple', 'plus', 'com.gluone.plus.monthly', 'demo-2000000123', 'active', now() + interval '21 days', true, 'Sandbox')", [u.id]);
    }
  }
  // Stock: unsold boxes, one assigned to the Erbil clinic, one blocked, one ended.
  for (let k = 0; k < 24; k++) await db.query("insert into sensors (serial, batch) values ($1, 'B-2026-11')", [String(serialN++)]);
  await db.query("insert into sensors (serial, batch, status, assigned_clinic_id) values ($1, 'B-2026-11', 'assigned', $2)", [String(serialN++), clinic2.id]);
  await db.query("insert into sensors (serial, batch, status, notes) values ($1, 'B-2026-09', 'blocked', 'Box damaged in transit')", [String(serialN++)]);
  await db.query("insert into sensors (serial, batch, status, ended_at, end_reason, paired_at) values ($1, 'B-2026-09', 'ended', now() - interval '3 days', 'expired', now() - interval '19 days')", [String(serialN++)]);
  await db.query("insert into ssn_log (serial, op, ok, detail) values ('5221042001', 'check', false, '{\"error\": \"Yuwell HTTP 503\"}')");

  return true;
}
