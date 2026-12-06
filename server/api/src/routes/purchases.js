// Subscriptions bought in the app (Apple in-app purchase / Google Play Billing) and the stores' server notifications.
import { timingSafeEqual } from 'node:crypto';

import { HttpError } from '../http.js';
import { entitlementFor, planForProduct, upsertSubscription } from '../services/plans.js';

export default async function purchaseRoutes(app, { db, config, services, log }) {
  app.get('/v1/plans', async () => {
    const { rows } = await db.query('select id, name, features, apple_product_ids, google_product_ids from plans order by sort');
    return { plans: rows.map((p) => ({ id: p.id, name: p.name, features: p.features, appleProductIds: p.apple_product_ids, googleProductIds: p.google_product_ids })) };
  });

  async function claim(platform, userId, v, externalId) {
    const existing = await db.one('select user_id from subscriptions where platform = $1 and external_id = $2', [platform, externalId]);
    if (existing?.user_id && existing.user_id !== userId) throw new HttpError(409, 'purchase_belongs_to_another_account');
    const planId = await planForProduct(db, platform, v.productId);
    if (!planId) throw new HttpError(400, 'unknown_product', v.productId);
    await upsertSubscription(db, {
      userId, platform, planId, productId: v.productId, externalId, status: v.status, expiresAt: v.expiresAt,
      autoRenew: v.autoRenew, environment: v.environment, raw: v.raw,
    });
    return entitlementFor(db, userId);
  }

  app.post('/v1/purchases/apple', {
    config: { rateLimit: { max: 20, timeWindow: '1 minute' } },
    preHandler: app.auth,
    schema: { body: { type: 'object', required: ['transactionId'], properties: { transactionId: { type: 'string', maxLength: 64 } } } },
  }, async (req) => {
    if (!services.apple) throw new HttpError(503, 'apple_not_configured');
    const v = await services.apple.verifyTransaction(req.body.transactionId);
    // The app passes the account id as appAccountToken, so a purchase can't be claimed by another account.
    if (v.appAccountToken && v.appAccountToken.toLowerCase() !== req.user.id) throw new HttpError(409, 'purchase_belongs_to_another_account');
    return claim('apple', req.user.id, v, v.originalTransactionId);
  });

  app.post('/v1/purchases/google', {
    config: { rateLimit: { max: 20, timeWindow: '1 minute' } },
    preHandler: app.auth,
    schema: { body: { type: 'object', required: ['purchaseToken', 'productId'], properties: { purchaseToken: { type: 'string', maxLength: 4096 }, productId: { type: 'string' } } } },
  }, async (req) => {
    if (!services.google) throw new HttpError(503, 'google_not_configured');
    const v = await services.google.verify(req.body.purchaseToken);
    if (!v) throw new HttpError(404, 'purchase_not_found');
    if (v.accountId && v.accountId !== req.user.id) throw new HttpError(409, 'purchase_belongs_to_another_account');
    const ent = await claim('google', req.user.id, v, req.body.purchaseToken);
    if (!v.acknowledged && v.status === 'active') {
      services.google.acknowledge(v.productId || req.body.productId, req.body.purchaseToken).catch((e) => log.warn({ err: e.message }, 'play acknowledge failed'));
    }
    return ent;
  });

  // App Store Server Notifications V2. Configure in App Store Connect → App → App Information.
  app.post('/v1/webhooks/apple', {
    config: { rateLimit: { max: 120, timeWindow: '1 minute' } }, schema: { body: { type: 'object', required: ['signedPayload'], properties: { signedPayload: { type: 'string' } } } } }, async (req, reply) => {
    if (!services.apple) return reply.code(503).send({ error: 'apple_not_configured' });
    const n = await services.apple.decodeNotification(req.body.signedPayload);
    const s = n.subscription;
    if (s) {
      const existing = await db.one("select user_id from subscriptions where platform = 'apple' and external_id = $1", [s.originalTransactionId]);
      const userId = existing?.user_id || (await db.one('select id from users where id::text = $1', [String(s.appAccountToken || '').toLowerCase()]))?.id || null;
      const planId = await planForProduct(db, 'apple', s.productId);
      if (planId) {
        await upsertSubscription(db, { userId, platform: 'apple', planId, productId: s.productId, externalId: s.originalTransactionId, status: s.status, expiresAt: s.expiresAt, autoRenew: s.autoRenew, environment: s.environment, raw: { notification: n.type, ...s.raw } });
      }
    }
    return { ok: true };
  });

  // Google Play real-time developer notifications via a Pub/Sub push subscription to
  // https://<server>/v1/webhooks/google?token=<GOOGLE_RTDN_TOKEN>
  app.post('/v1/webhooks/google', { config: { rateLimit: { max: 120, timeWindow: '1 minute' } } }, async (req, reply) => {
    const tok = Buffer.from(String(req.query.token || ''));
    const want = Buffer.from(config.google.rtdnToken || '');
    if (!want.length || tok.length !== want.length || !timingSafeEqual(tok, want)) return reply.code(401).send({ error: 'unauthorized' });
    if (!services.google) return reply.code(503).send({ error: 'google_not_configured' });
    let msg;
    try {
      msg = JSON.parse(Buffer.from(req.body?.message?.data || '', 'base64').toString('utf8'));
    } catch {
      return { ok: true }; // malformed: ack so Pub/Sub doesn't retry forever
    }
    const token = msg.subscriptionNotification?.purchaseToken;
    if (!token) return { ok: true }; // test notifications and one-time products
    const v = await services.google.verify(token);
    if (!v) return { ok: true };
    const status = msg.subscriptionNotification.notificationType === 12 ? 'revoked' : v.status; // 12 = SUBSCRIPTION_REVOKED
    const planId = await planForProduct(db, 'google', v.productId);
    if (planId) {
      const existing = await db.one("select user_id from subscriptions where platform = 'google' and external_id = $1", [token]);
      const byAccount = v.accountId ? await db.one('select id from users where id::text = $1', [v.accountId]) : null;
      await upsertSubscription(db, { userId: existing?.user_id || byAccount?.id || null, platform: 'google', planId, productId: v.productId, externalId: token, status, expiresAt: v.expiresAt, autoRenew: v.autoRenew, environment: v.environment, raw: v.raw });
    }
    return { ok: true };
  });
}
