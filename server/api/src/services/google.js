// Google service-account OAuth (for FCM and the Play Developer API) and Play subscription verification.
import { createSign } from 'node:crypto';

export function createGoogleAuth(serviceAccountJson, fetchImpl = fetch) {
  if (!serviceAccountJson) return null;
  const sa = typeof serviceAccountJson === 'string' ? JSON.parse(serviceAccountJson) : serviceAccountJson;
  const cache = new Map();

  async function token(scope) {
    const hit = cache.get(scope);
    if (hit && hit.exp > Date.now() + 60_000) return hit.token;
    const now = Math.floor(Date.now() / 1000);
    const b64 = (o) => Buffer.from(JSON.stringify(o)).toString('base64url');
    const unsigned = `${b64({ alg: 'RS256', typ: 'JWT' })}.${b64({ iss: sa.client_email, scope, aud: sa.token_uri || 'https://oauth2.googleapis.com/token', iat: now, exp: now + 3600 })}`;
    const sig = createSign('RSA-SHA256').update(unsigned).sign(sa.private_key).toString('base64url');
    const res = await fetchImpl(sa.token_uri || 'https://oauth2.googleapis.com/token', {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion: `${unsigned}.${sig}` }),
    });
    if (!res.ok) throw new Error(`Google OAuth ${res.status}: ${await res.text()}`);
    const j = await res.json();
    cache.set(scope, { token: j.access_token, exp: Date.now() + j.expires_in * 1000 });
    return j.access_token;
  }

  return { token, projectId: sa.project_id };
}

const STATE = {
  SUBSCRIPTION_STATE_ACTIVE: 'active',
  SUBSCRIPTION_STATE_IN_GRACE_PERIOD: 'grace',
  SUBSCRIPTION_STATE_CANCELED: 'active', // cancelled = won't renew, still valid until expiry
  SUBSCRIPTION_STATE_ON_HOLD: 'expired',
  SUBSCRIPTION_STATE_PAUSED: 'expired',
  SUBSCRIPTION_STATE_EXPIRED: 'expired',
  SUBSCRIPTION_STATE_PENDING: 'expired',
  SUBSCRIPTION_STATE_PENDING_PURCHASE_CANCELED: 'expired',
};

/** Google Play subscriptions (purchases.subscriptionsv2). */
export function createGooglePlay({ auth, packageName }, fetchImpl = fetch) {
  const base = `https://androidpublisher.googleapis.com/androidpublisher/v3/applications/${encodeURIComponent(packageName)}/purchases`;
  const SCOPE = 'https://www.googleapis.com/auth/androidpublisher';

  async function call(url, init = {}) {
    if (!auth) throw new Error('GOOGLE_SERVICE_ACCOUNT_FILE is not configured');
    const res = await fetchImpl(url, { ...init, headers: { Authorization: `Bearer ${await auth.token(SCOPE)}`, 'Content-Type': 'application/json', ...(init.headers || {}) } });
    if (res.status === 404 || res.status === 410) return null;
    if (!res.ok) throw new Error(`Play API ${res.status}: ${await res.text()}`);
    const text = await res.text();
    return text ? JSON.parse(text) : {};
  }

  return {
    async verify(purchaseToken) {
      const j = await call(`${base}/subscriptionsv2/tokens/${encodeURIComponent(purchaseToken)}`);
      if (!j) return null;
      const item = (j.lineItems || []).reduce((a, b) => (!a || new Date(b.expiryTime) > new Date(a.expiryTime) ? b : a), null);
      let status = STATE[j.subscriptionState] || 'expired';
      const expiresAt = item?.expiryTime ? new Date(item.expiryTime) : null;
      if (status === 'active' && expiresAt && expiresAt < new Date()) status = 'expired';
      return {
        productId: item?.productId || null,
        expiresAt,
        status,
        autoRenew: Boolean(item?.autoRenewingPlan?.autoRenewEnabled),
        accountId: j.externalAccountIdentifiers?.obfuscatedExternalAccountId || null,
        acknowledged: j.acknowledgementState === 'ACKNOWLEDGEMENT_STATE_ACKNOWLEDGED',
        environment: j.testPurchase ? 'Sandbox' : 'Production',
        raw: j,
      };
    },
    async acknowledge(productId, purchaseToken) {
      await call(`${base}/subscriptions/${encodeURIComponent(productId)}/tokens/${encodeURIComponent(purchaseToken)}:acknowledge`, { method: 'POST', body: '{}' });
    },
  };
}
