// Per-account protection for sign-in (app and portal): after MAX_FAILURES wrong passwords or authenticator codes
// in a row the account is locked for LOCK_MINUTES. Together with the per-IP rate limit this makes guessing a
// password, or the 6-digit authenticator code, impractical. Every failure and lock is written to the audit log.
import { HttpError } from '../http.js';
import { verifyPassword } from '../security.js';

export const MAX_FAILURES = 10;
export const LOCK_MINUTES = 15;

export function createLoginGuard(db) {
  return {
    /** Throws nothing; returns the lock end if the account is currently locked. */
    lockedUntil(user) {
      const until = user.locked_until ? new Date(user.locked_until) : null;
      return until && until.getTime() > Date.now() ? until : null;
    },

    async failed(user, req, reason) {
      const row = await db.one(
        `update users set failed_logins = failed_logins + 1,
           locked_until = case when failed_logins + 1 >= $2 then now() + ($3 || ' minutes')::interval else locked_until end
         where id = $1 returning failed_logins, locked_until`,
        [user.id, MAX_FAILURES, String(LOCK_MINUTES)],
      );
      const locked = row.failed_logins >= MAX_FAILURES;
      await db.query(
        'insert into audit_log (actor_id, actor_role, action, target_type, target_id, ip, meta) values (null, null, $1, $2, $3, $4, $5)',
        [locked ? 'auth.locked' : 'auth.login_failed', 'user', user.id, req.ip, { reason, failures: row.failed_logins }],
      );
      return locked;
    },

    /** Asks a signed-in person for their password again. Wrong ones count towards the lock, as at sign-in. */
    async confirmPassword(req, password) {
      if (this.lockedUntil(req.user)) throw new HttpError(423, 'account_locked');
      if (!(await verifyPassword(password, req.user.password_hash))) {
        await this.failed(req.user, req, 'password');
        throw new HttpError(401, 'invalid_credentials');
      }
      await db.query('update users set failed_logins = 0, locked_until = null where id = $1 and failed_logins > 0', [req.user.id]);
    },

    async succeeded(user) {
      await db.query('update users set failed_logins = 0, locked_until = null, last_login_at = now() where id = $1', [user.id]);
    },
  };
}
