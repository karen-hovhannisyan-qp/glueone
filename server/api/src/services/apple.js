// App Store subscriptions through Apple's official App Store Server Library.
// Needs: APPLE_ISSUER_ID, APPLE_KEY_ID, APPLE_PRIVATE_KEY_FILE (In-App Purchase key from App Store Connect),
// APPLE_BUNDLE_ID, APPLE_APP_ID (numeric, required for Production) and APPLE_ROOT_CERTS_DIR containing
// Apple's root certificates (AppleRootCA-G3.cer etc. from https://www.apple.com/certificateauthority/).
import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';

const STATUS = { 1: 'active', 2: 'expired', 3: 'grace', 4: 'grace', 5: 'revoked' };

export async function createAppleStore(cfg) {
  if (!cfg.issuerId || !cfg.keyId || !cfg.privateKey || !cfg.rootCertsDir) return null;
  const lib = await import('@apple/app-store-server-library');
  const roots = readdirSync(cfg.rootCertsDir).filter((f) => /\.(cer|der)$/i.test(f)).map((f) => readFileSync(join(cfg.rootCertsDir, f)));
  const envs = cfg.environment === 'Sandbox' ? [lib.Environment.SANDBOX] : [lib.Environment.PRODUCTION, lib.Environment.SANDBOX];
  const clients = Object.fromEntries(envs.map((e) => [e, new lib.AppStoreServerAPIClient(cfg.privateKey, cfg.keyId, cfg.issuerId, cfg.bundleId, e)]));
  const verifiers = Object.fromEntries(
    envs.map((e) => [e, new lib.SignedDataVerifier(roots, true, e, cfg.bundleId, e === lib.Environment.PRODUCTION ? cfg.appAppleId : undefined)]),
  );

  async function inAnyEnv(fn) {
    let last;
    for (const e of envs) {
      try {
        return await fn(e);
      } catch (err) {
        last = err;
        // 4040010 = TransactionIdNotFound: try the next environment (sandbox purchases by App Review).
        if (err?.apiError !== 4040010 && err?.httpStatusCode !== 404) throw err;
      }
    }
    throw last;
  }

  async function statusFor(env, originalTransactionId) {
    const res = await clients[env].getAllSubscriptionStatuses(originalTransactionId);
    for (const group of res.data || []) {
      for (const item of group.lastTransactions || []) {
        if (item.originalTransactionId !== originalTransactionId) continue;
        const tx = await verifiers[env].verifyAndDecodeTransaction(item.signedTransactionInfo);
        const renewal = item.signedRenewalInfo ? await verifiers[env].verifyAndDecodeRenewalInfo(item.signedRenewalInfo) : null;
        return {
          originalTransactionId,
          productId: tx.productId,
          expiresAt: tx.expiresDate ? new Date(tx.expiresDate) : null,
          status: tx.revocationDate ? 'revoked' : STATUS[item.status] || 'expired',
          autoRenew: renewal ? renewal.autoRenewStatus === 1 : null,
          appAccountToken: tx.appAccountToken || null,
          environment: env,
          raw: { status: item.status, tx },
        };
      }
    }
    return null;
  }

  return {
    /** Verify a purchase the app reports (StoreKit transaction id). */
    async verifyTransaction(transactionId) {
      return inAnyEnv(async (env) => {
        const info = await clients[env].getTransactionInfo(String(transactionId));
        const tx = await verifiers[env].verifyAndDecodeTransaction(info.signedTransactionInfo);
        return (await statusFor(env, tx.originalTransactionId)) || {
          originalTransactionId: tx.originalTransactionId,
          productId: tx.productId,
          expiresAt: tx.expiresDate ? new Date(tx.expiresDate) : null,
          status: 'expired',
          autoRenew: null,
          appAccountToken: tx.appAccountToken || null,
          environment: env,
          raw: { tx },
        };
      });
    },
    /** App Store Server Notifications V2: verify the signed payload, then re-read the subscription's status. */
    async decodeNotification(signedPayload) {
      let lastErr;
      for (const env of envs) {
        try {
          const n = await verifiers[env].verifyAndDecodeNotification(signedPayload);
          const tx = n.data?.signedTransactionInfo ? await verifiers[env].verifyAndDecodeTransaction(n.data.signedTransactionInfo) : null;
          if (!tx?.originalTransactionId) return { type: n.notificationType, subscription: null };
          return { type: n.notificationType, subscription: await statusFor(env, tx.originalTransactionId) };
        } catch (e) {
          lastErr = e;
        }
      }
      throw lastErr;
    },
  };
}
