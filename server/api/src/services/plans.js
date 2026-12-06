// Plans, entitlements and subscription records.

export async function entitlementFor(db, userId) {
  const sub = await db.one(
    `select s.*, p.sort from subscriptions s join plans p on p.id = s.plan_id
      where s.user_id = $1 and s.status in ('active', 'grace') and (s.expires_at is null or s.expires_at > now())
      order by p.sort desc, s.expires_at desc nulls first limit 1`,
    [userId],
  );
  const plan = await db.one('select id, name, features from plans where id = $1', [sub?.plan_id || 'free']);
  return {
    plan: { id: plan.id, name: plan.name, features: plan.features },
    subscription: sub ? publicSubscription(sub) : null,
  };
}

export function publicSubscription(s) {
  return {
    id: s.id,
    platform: s.platform,
    planId: s.plan_id,
    productId: s.product_id,
    status: s.status,
    expiresAt: s.expires_at,
    autoRenew: s.auto_renew,
    environment: s.environment,
    updatedAt: s.updated_at,
  };
}

export async function planForProduct(db, platform, productId) {
  const col = platform === 'apple' ? 'apple_product_ids' : 'google_product_ids';
  const r = await db.one(`select id from plans where $1 = any(${col}) order by sort desc limit 1`, [productId]);
  return r?.id || null;
}

export async function upsertSubscription(db, s) {
  return db.one(
    `insert into subscriptions (user_id, platform, plan_id, product_id, external_id, status, expires_at, auto_renew, environment, raw)
     values ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)
     on conflict (platform, external_id) do update set
       user_id = coalesce(subscriptions.user_id, excluded.user_id), plan_id = excluded.plan_id, product_id = excluded.product_id,
       status = excluded.status, expires_at = excluded.expires_at, auto_renew = excluded.auto_renew,
       environment = excluded.environment, raw = excluded.raw, updated_at = now()
     returning *`,
    [s.userId, s.platform, s.planId, s.productId, s.externalId, s.status, s.expiresAt, s.autoRenew, s.environment, s.raw ?? null],
  );
}
