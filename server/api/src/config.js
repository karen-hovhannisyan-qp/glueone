// All configuration comes from environment variables. See .env.example for descriptions.
import { readFileSync } from 'node:fs';

function bool(v, dflt = false) {
  if (v === undefined || v === '') return dflt;
  return /^(1|true|yes|on)$/i.test(v);
}

function fileOrNull(path) {
  if (!path) return null;
  return readFileSync(path, 'utf8');
}

export function loadConfig(env = process.env) {
  const cfg = {
    port: Number(env.PORT || 8080),
    host: env.HOST || '0.0.0.0',
    databaseUrl: env.DATABASE_URL || 'postgres://postgres@127.0.0.1:5432/gluone',
    publicUrl: (env.PUBLIC_URL || 'http://localhost:8080').replace(/\/$/, ''),
    trustProxy: bool(env.TRUST_PROXY, true),
    // Requests per minute per IP address, for every endpoint together (sign-in endpoints have their own, lower limits).
    rateLimitPerMinute: Number(env.RATE_LIMIT_PER_MINUTE || 300),
    production: env.NODE_ENV === 'production',

    // 32 random bytes, base64. Encrypts backed-up sensor keys. Losing it makes existing backups unreadable.
    sensorKeySecret: env.SENSOR_KEY_SECRET || '',
    // When true, a sensor must be imported into stock (portal → Sensors) before anyone can pair it.
    activationRequired: bool(env.ACTIVATION_REQUIRED, false),

    appSessionDays: Number(env.APP_SESSION_DAYS || 180),
    portalSessionHours: Number(env.PORTAL_SESSION_HOURS || 12),
    consentVersion: env.CONSENT_VERSION || '2026-11',

    bootstrapAdminEmail: env.BOOTSTRAP_ADMIN_EMAIL || '',
    bootstrapAdminPassword: env.BOOTSTRAP_ADMIN_PASSWORD || '',

    yuwell: {
      url: env.YUWELL_URL || undefined,
      encrypted: env.YUWELL_MODE !== 'plain',
    },

    mail: {
      smtpUrl: env.SMTP_URL || '',
      from: env.MAIL_FROM || 'Glu-One <no-reply@localhost>',
    },

    google: {
      serviceAccountJson: env.GOOGLE_SERVICE_ACCOUNT_JSON || fileOrNull(env.GOOGLE_SERVICE_ACCOUNT_FILE),
      fcmProjectId: env.FCM_PROJECT_ID || '',
      androidPackage: env.ANDROID_PACKAGE || 'com.gluone.app',
      rtdnToken: env.GOOGLE_RTDN_TOKEN || '',
    },

    apple: {
      bundleId: env.APPLE_BUNDLE_ID || 'com.gluone.app',
      appAppleId: env.APPLE_APP_ID ? Number(env.APPLE_APP_ID) : undefined,
      issuerId: env.APPLE_ISSUER_ID || '',
      keyId: env.APPLE_KEY_ID || '',
      privateKey: env.APPLE_PRIVATE_KEY || fileOrNull(env.APPLE_PRIVATE_KEY_FILE),
      rootCertsDir: env.APPLE_ROOT_CERTS_DIR || '',
      environment: env.APPLE_ENVIRONMENT || 'Production',
    },

    alerts: {
      // Minutes without new data before followers get a "no data" alert.
      followerSignalLossMinutes: Number(env.FOLLOWER_SIGNAL_LOSS_MINUTES || 30),
    },

    // App Review: accounts that receive simulated readings every 3 minutes, so reviewers without a sensor can
    // see live sharing. Comma-separated emails. Only ever list demo accounts (see src/seed-review.js).
    // Local preview and staging: fill an empty database with demo data on first start. Never set in production.
    seedDemoOnEmpty: bool(env.SEED_DEMO_ON_EMPTY, false),
    demoFeedEmails: (env.DEMO_FEED_EMAILS || '').split(',').map((e) => e.trim().toLowerCase()).filter(Boolean),
  };
  return cfg;
}

export function checkProductionConfig(cfg) {
  const problems = [];
  if (!cfg.sensorKeySecret || Buffer.from(cfg.sensorKeySecret, 'base64').length !== 32) {
    problems.push('SENSOR_KEY_SECRET must be 32 random bytes in base64 (openssl rand -base64 32)');
  }
  if (!cfg.publicUrl.startsWith('https://')) problems.push('PUBLIC_URL must be https:// in production');
  if (!cfg.mail.smtpUrl) problems.push('SMTP_URL is not set: password reset emails will only be logged');
  if (cfg.seedDemoOnEmpty) problems.push('SEED_DEMO_ON_EMPTY is set: demo accounts with a public password would be created on an empty database');
  return problems;
}
