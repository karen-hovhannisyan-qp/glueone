// Consent to storing health data (GDPR Art. 7(3) and 9). Readings, journal, alert events, diabetes type and alert
// thresholds rest on it. The account, billing and sensor verification rest on the contract and don't look here.
import { HttpError, audit } from '../http.js';

export const consentWithdrawn = () => new HttpError(403, 'consent_withdrawn', 'consent to store health data was withdrawn');

/**
 * Runs fn(tx, deletedBefore), which writes health data, only while the person's consent is valid. The lock on the user row makes a
 * withdrawal wait for a write that has already started, so nothing is stored after the withdrawal is confirmed.
 * If deletedBefore is set, the person deleted everything up to that time: fn must not store anything older.
 */
export async function withHealthConsent(db, userId, fn) {
  return db.tx(async (tx) => {
    const u = await tx.one('select health_consent_withdrawn_at, health_data_deleted_before from users where id = $1 for share', [userId]);
    if (!u) throw new HttpError(401, 'unauthorized');
    if (u.health_consent_withdrawn_at) throw consentWithdrawn();
    return fn(tx, u.health_data_deleted_before);
  });
}

/** For showing a person's health data to somebody else (family, doctor), and for a phone that asks whether it may upload. */
export async function assertHealthConsent(db, userId) {
  if (await db.one('select 1 from users where id = $1 and health_consent_withdrawn_at is not null', [userId])) throw consentWithdrawn();
}

/** Repeating it keeps the time of the first withdrawal. */
export async function withdrawConsent(db, req) {
  return db.tx(async (tx) => {
    const user = await tx.one(
      'update users set health_consent_withdrawn_at = now() where id = $1 and health_consent_withdrawn_at is null returning *',
      [req.user.id],
    );
    if (!user) return tx.one('select * from users where id = $1', [req.user.id]);
    await audit(tx, req, 'consent.withdraw', 'user', user.id);
    return user;
  });
}

export async function giveConsent(db, req, version) {
  return db.tx(async (tx) => {
    const user = await tx.one(
      'update users set consent_version = $2, consent_at = now(), health_consent_withdrawn_at = null where id = $1 returning *',
      [req.user.id, version],
    );
    await audit(tx, req, 'consent.give', 'user', user.id, { version });
    return user;
  });
}

/**
 * Everything that was stored on the basis of the consent. Only after a withdrawal: otherwise the phone would upload it
 * again. What the person logs after the withdrawal stays on the phone and may be uploaded once consent is given again.
 */
export async function deleteHealthData(db, req) {
  return db.tx(async (tx) => {
    const user = await tx.one(
      `update users set diabetes_type = null, alert_settings = '{}', health_data_deleted_before = health_consent_withdrawn_at
        where id = $1 and health_consent_withdrawn_at is not null returning *`,
      [req.user.id],
    );
    if (!user) throw new HttpError(409, 'consent_active', 'withdraw consent before deleting health data');
    await tx.query('delete from readings where user_id = $1', [user.id]);
    await tx.query('delete from journal where user_id = $1', [user.id]);
    await tx.query('delete from alert_events where user_id = $1', [user.id]);
    await audit(tx, req, 'health_data.delete', 'user', user.id);
    return user;
  });
}
