import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';

import { setupReviewAccounts } from '../src/services/reviewAccounts.js';
import { setup } from './helpers.js';

let env;
before(async () => { env = await setup({ env: { DEMO_FEED_EMAILS: 'Demo.Person@review.test' } }); });
after(async () => env.close());

test('review accounts: the reviewer follows a demo person who gets live simulated readings', async () => {
  const { app, db, services, clock, config } = env;
  const opts = { reviewerEmail: 'review@review.test', reviewerPassword: 'review password 1', demoEmail: 'demo.person@review.test', consentVersion: config.consentVersion };
  await setupReviewAccounts(db, opts);
  await setupReviewAccounts(db, opts); // running it again changes nothing
  assert.equal((await db.one("select count(*)::int n from shares where kind = 'follower' and status = 'active'")).n, 1);

  // Somebody tried withdrawing consent on the demo account: running it again brings the feed back.
  await db.query("update users set health_consent_withdrawn_at = now() where email = 'demo.person@review.test'");
  assert.equal(await services.demoFeed.tick(), 0);
  await setupReviewAccounts(db, opts);

  assert.equal(await services.demoFeed.tick(), 24 * 20 + 1); // the last 24 hours, every 3 minutes
  assert.equal(await services.demoFeed.tick(), 0);
  clock.now += 9 * 60_000;
  const added = await services.demoFeed.tick();
  assert.ok(added >= 2 && added <= 3, `added ${added}`);

  const login = await app.inject({ method: 'POST', url: '/v1/auth/login', payload: { email: 'review@review.test', password: 'review password 1' } });
  const h = { authorization: `Bearer ${login.json().token}` };
  const following = (await app.inject({ method: 'GET', url: '/v1/following', headers: h })).json().following;
  assert.equal(following.length, 1);
  assert.equal(following[0].name, 'Sara (demo)');
  assert.ok(clock.now - following[0].latest.t < 3 * 60_000);
  assert.ok([-2, -1, 0, 1, 2].includes(following[0].latest.trend));
  const r = await app.inject({ method: 'GET', url: `/v1/following/${following[0].ownerId}/readings?from=${clock.now - 86_400_000}&to=${clock.now}`, headers: h });
  assert.ok(r.json().readings.length > 400);
  for (const x of r.json().readings) assert.ok(x.mgdl >= 40 && x.mgdl <= 400);
});

test('the demo feed does nothing without DEMO_FEED_EMAILS', async () => {
  const { services, config } = env;
  const saved = config.demoFeedEmails;
  config.demoFeedEmails = [];
  try {
    assert.equal(await services.demoFeed.tick(), 0);
  } finally {
    config.demoFeedEmails = saved;
  }
});
