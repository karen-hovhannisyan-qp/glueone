// Request helpers shared by all routes: errors, authentication, roles, auditing.
import { sha256 } from './security.js';

export class HttpError extends Error {
  constructor(status, code, detail) {
    super(detail || code);
    this.status = status;
    this.code = code;
    this.detail = detail;
  }
}

export const PORTAL_COOKIE = 'glu_portal';
const STAFF = new Set(['support', 'admin']);
const PORTAL_ROLES = new Set(['clinician', 'support', 'admin']);

export const isStaff = (user) => STAFF.has(user?.role);
export const isPortalRole = (user) => PORTAL_ROLES.has(user?.role);

export function publicUser(u) {
  return {
    id: u.id,
    email: u.email,
    name: u.name,
    phone: u.phone,
    language: u.language,
    role: u.role,
    diabetesType: u.diabetes_type,
    alertSettings: u.alert_settings || {},
    healthConsentWithdrawnAt: u.health_consent_withdrawn_at,
    totpEnabled: u.totp_enabled,
    mustChangePassword: u.must_change_password,
    createdAt: u.created_at,
  };
}

/**
 * Resolves the session from `Authorization: Bearer <token>` (app) or the portal cookie.
 * Cookie-authenticated requests that change state must carry `X-Glu-Portal: 1`: browsers only send that
 * custom header from our own pages, which blocks cross-site request forgery.
 */
export function authPlugin(app, { db }) {
  async function resolve(req) {
    let token = null;
    let viaCookie = false;
    const h = req.headers.authorization;
    if (h && h.startsWith('Bearer ')) token = h.slice(7).trim();
    else if (req.cookies?.[PORTAL_COOKIE]) {
      token = req.cookies[PORTAL_COOKIE];
      viaCookie = true;
    }
    if (!token) return null;
    const row = await db.one(
      `select s.id as session_id, s.kind, s.scope, s.last_seen_at, u.*
         from sessions s join users u on u.id = s.user_id
        where s.token_hash = $1 and s.expires_at > now()`,
      [sha256(token)],
    );
    if (!row || row.disabled_at) return null;
    if (viaCookie && req.method !== 'GET' && req.method !== 'HEAD' && req.headers['x-glu-portal'] !== '1') {
      throw new HttpError(403, 'csrf', 'missing X-Glu-Portal header');
    }
    if (Date.now() - new Date(row.last_seen_at).getTime() > 5 * 60_000) {
      db.query('update sessions set last_seen_at = now() where id = $1', [row.session_id]).catch(() => {});
    }
    return { user: row, session: { id: row.session_id, kind: row.kind, scope: row.scope, viaCookie } };
  }

  app.decorateRequest('user', null);
  app.decorateRequest('session', null);

  /** preHandler: any signed-in user with a full session. */
  app.decorate('auth', async (req) => {
    const r = await resolve(req);
    if (!r) throw new HttpError(401, 'unauthorized');
    if (r.session.scope !== 'full') throw new HttpError(403, 'totp_setup_required');
    req.user = r.user;
    req.session = r.session;
  });

  /** preHandler: like auth, but also accepts the limited session used while enrolling TOTP. */
  app.decorate('authAnyScope', async (req) => {
    const r = await resolve(req);
    if (!r) throw new HttpError(401, 'unauthorized');
    req.user = r.user;
    req.session = r.session;
  });

  app.decorate('requireRole', (...roles) => async (req) => {
    if (!roles.includes(req.user?.role)) throw new HttpError(403, 'forbidden');
  });
}

export async function audit(db, req, action, targetType = null, targetId = null, meta = null) {
  await db.query(
    `insert into audit_log (actor_id, actor_role, action, target_type, target_id, ip, meta)
     values ($1, $2, $3, $4, $5, $6, $7)`,
    [req.user?.id || null, req.user?.role || null, action, targetType, targetId == null ? null : String(targetId), req.ip, meta],
  );
}

export function clampInt(v, min, max, dflt) {
  const n = Number.parseInt(v, 10);
  if (!Number.isFinite(n)) return dflt;
  return Math.min(max, Math.max(min, n));
}

export function msToDate(ms, name = 'time') {
  const n = Number(ms);
  if (!Number.isFinite(n) || n < 1_500_000_000_000 || n > 4_000_000_000_000) throw new HttpError(400, 'invalid_request', `${name} must be epoch milliseconds`);
  return new Date(n);
}

export const SERIAL_RE = /^[0-9]{10}$/;
export const SSN_RE = /^[0-9A-Z]{21}$/;
export const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
