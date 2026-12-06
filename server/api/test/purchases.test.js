import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';

import { setup, signup } from './helpers.js';

let env;
const appleTx = new Map();
const googleTokens = new Map();

before(async () => {
  env = await setup({
    env: { GOOGLE_RTDN_TOKEN: 'rtdn-secret' },
    overrides: {
      apple: {
        async verifyTransaction(id) {
          const v = appleTx.get(id);
          if (!v) throw Object.assign(new Error('not found'), { httpStatusCode: 404 });
          return v;
        },
        async decodeNotification() { return { type: 'EXPIRED', subscription: { ...appleTx.get('1000'), status: 'expired' } }; },
      },
      google: {
        acknowledged: [],
        async verify(token) { return googleTokens.get(token) || null; },
        async acknowledge(productId, token) { this.acknowledged.push(token); },
      },
    },
  });
});
after(async () => env.close());

test('an App Store purchase unlocks Plus for that account only', async () => {
  const { app } = env;
  const u = await signup(app, 'buyer@example.com');
  appleTx.set('1000', { originalTransactionId: '9000', productId: 'com.gluone.plus.monthly', expiresAt: new Date(Date.now() + 30 * 86400000), status: 'active', autoRenew: true, appAccountToken: u.user.id, environment: 'Sandbox', raw: {} });
  const r = await app.inject({ method: 'POST', url: '/v1/purchases/apple', headers: u.h, payload: { transactionId: '1000' } });
  assert.equal(r.statusCode, 200, r.body);
  assert.equal(r.json().plan.id, 'plus');
  assert.equal(r.json().plan.features.maxFollowers, 10);

  const other = await signup(app, 'other@example.com');
  const steal = await app.inject({ method: 'POST', url: '/v1/purchases/apple', headers: other.h, payload: { transactionId: '1000' } });
  assert.equal(steal.statusCode, 409);

  // Apple tells us the subscription expired.
  const hook = await app.inject({ method: 'POST', url: '/v1/webhooks/apple', payload: { signedPayload: 'eyJ...' } });
  assert.equal(hook.statusCode, 200);
  const me = await app.inject({ method: 'GET', url: '/v1/me', headers: u.h });
  assert.equal(me.json().plan.id, 'free');
});

test('a Google Play purchase is verified, acknowledged and updated by notifications', async () => {
  const { app, services } = env;
  const u = await signup(app, 'android@example.com');
  googleTokens.set('tok-1', { productId: 'gluone_plus', expiresAt: new Date(Date.now() + 86400000), status: 'active', autoRenew: true, accountId: u.user.id, acknowledged: false, environment: 'Sandbox', raw: {} });
  const r = await app.inject({ method: 'POST', url: '/v1/purchases/google', headers: u.h, payload: { purchaseToken: 'tok-1', productId: 'gluone_plus' } });
  assert.equal(r.json().plan.id, 'plus');
  await new Promise((res) => setTimeout(res, 10));
  assert.deepEqual(services.google.acknowledged, ['tok-1']);

  const data = Buffer.from(JSON.stringify({ subscriptionNotification: { purchaseToken: 'tok-1', subscriptionId: 'gluone_plus', notificationType: 12 } })).toString('base64');
  const noToken = await app.inject({ method: 'POST', url: '/v1/webhooks/google', payload: { message: { data } } });
  assert.equal(noToken.statusCode, 401);
  const hook = await app.inject({ method: 'POST', url: '/v1/webhooks/google?token=rtdn-secret', payload: { message: { data } } });
  assert.equal(hook.statusCode, 200);
  const me = await app.inject({ method: 'GET', url: '/v1/me', headers: u.h });
  assert.equal(me.json().plan.id, 'free', 'revoked');
});

test('plans are public', async () => {
  const r = await env.app.inject({ method: 'GET', url: '/v1/plans' });
  assert.deepEqual(r.json().plans.map((p) => p.id), ['free', 'plus']);
  assert.deepEqual(r.json().plans[1].appleProductIds, ['com.gluone.plus.monthly', 'com.gluone.plus.yearly']);
});
