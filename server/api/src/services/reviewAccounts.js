// Accounts for App Store / Google Play review: a "demo person" whose readings come from the demo feed, and a
// reviewer account that follows them. Safe to run again; it resets the passwords and makes sure the share exists.
import { hashPassword } from '../security.js';

export async function setupReviewAccounts(db, { reviewerEmail, reviewerPassword, demoEmail, demoName = 'Sara (demo)', consentVersion }) {
  const pw = await hashPassword(reviewerPassword);
  const upsert = (email, name, alerts) => db.one(
    `insert into users (email, password_hash, name, role, language, diabetes_type, alert_settings, consent_version, consent_at)
     values ($1, $2, $3, 'user', 'en', $4, $5, $6, now())
     on conflict ((lower(email))) do update set password_hash = excluded.password_hash, name = excluded.name, disabled_at = null,
       consent_version = excluded.consent_version, consent_at = excluded.consent_at, health_consent_withdrawn_at = null,
       health_data_deleted_before = null
     returning *`,
    [email.toLowerCase(), pw, name, alerts ? 'type1' : null, alerts || {}, consentVersion],
  );
  const demo = await upsert(demoEmail, demoName, { lowMgdl: 70, highMgdl: 250, urgentLowMgdl: 55 });
  const reviewer = await upsert(reviewerEmail, 'App Review', null);
  const share = await db.one("select id from shares where owner_id = $1 and follower_id = $2 and kind = 'follower' and status = 'active'", [demo.id, reviewer.id]);
  if (!share) {
    await db.query(
      "insert into shares (owner_id, kind, follower_id, label, status, accepted_at) values ($1, 'follower', $2, 'App Review', 'active', now())",
      [demo.id, reviewer.id],
    );
  }
  return { demo, reviewer };
}
