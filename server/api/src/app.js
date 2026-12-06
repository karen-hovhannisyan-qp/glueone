import { existsSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

import cookie from '@fastify/cookie';
import helmet from '@fastify/helmet';
import rateLimit from '@fastify/rate-limit';
import fastifyStatic from '@fastify/static';
import Fastify from 'fastify';

import { HttpError, authPlugin } from './http.js';
import authRoutes from './routes/auth.js';
import meRoutes from './routes/me.js';
import clinicRoutes from './routes/portal/clinic.js';
import portalAuthRoutes from './routes/portal/auth.js';
import staffRoutes from './routes/portal/staff.js';
import purchaseRoutes from './routes/purchases.js';
import sensorRoutes from './routes/sensors.js';
import shareRoutes from './routes/shares.js';
import syncRoutes from './routes/sync.js';
import { createAlerts } from './services/alerts.js';
import { createAppleStore } from './services/apple.js';
import { createDemoFeed } from './services/demoFeed.js';
import { createGoogleAuth, createGooglePlay } from './services/google.js';
import { createMailer } from './services/mailer.js';
import { entitlementFor } from './services/plans.js';
import { createPush } from './services/push.js';
import { createSecretbox } from './security.js';
import { YuwellClient } from './vendor/yuwell/client.js';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');

/** Builds every service from config. Tests pass their own fakes through `overrides`. */
export async function createServices(config, db, log, overrides = {}) {
  const googleAuth = overrides.googleAuth ?? createGoogleAuth(config.google.serviceAccountJson);
  const mailer = overrides.mailer ?? createMailer(config.mail, log);
  const push = overrides.push ?? createPush({ auth: googleAuth, projectId: config.google.fcmProjectId || googleAuth?.projectId }, db, log);
  const services = {
    mailer,
    push,
    secretbox: overrides.secretbox ?? createSecretbox(config.sensorKeySecret),
    yuwell: overrides.yuwell ?? new YuwellClient({ url: config.yuwell.url, encrypted: config.yuwell.encrypted }),
    apple: 'apple' in overrides ? overrides.apple : await createAppleStore(config.apple),
    google: 'google' in overrides ? overrides.google : googleAuth ? createGooglePlay({ auth: googleAuth, packageName: config.google.androidPackage }) : null,
    entitlementFor: (userId) => entitlementFor(db, userId),
  };
  services.alerts = overrides.alerts ?? createAlerts({ db, push, config, log, now: overrides.now });
  services.demoFeed = createDemoFeed({ db, alerts: services.alerts, config, log, now: overrides.now });
  return services;
}

/** Access logs never contain secrets: webhook tokens in the query string are masked. */
function redactUrl(url) {
  return String(url).replace(/([?&]token=)[^&]*/g, '$1[redacted]');
}

export async function buildApp({ config, db, services, logger = true }) {
  if (logger && typeof logger === 'object') {
    logger = { ...logger, serializers: { ...(logger.serializers || {}), req: (req) => ({ method: req.method, url: redactUrl(req.url), ip: req.ip, requestId: req.id }) } };
  }
  // Requests are small JSON; the readings upload sets its own, larger limit.
  const app = Fastify({ logger, trustProxy: config.trustProxy, bodyLimit: 256 * 1024 });
  const log = app.log;
  // `services` may be a factory that receives the app's logger.
  if (typeof services === 'function') services = await services(log);
  app.decorate('services', services);

  await app.register(cookie);
  // One ceiling for every client, with tighter limits on sign-in and code endpoints (set per route).
  await app.register(rateLimit, { global: true, max: config.rateLimitPerMinute, timeWindow: '1 minute' });
  app.addHook('onSend', async (req, reply) => {
    reply.header('Permissions-Policy', 'camera=(), microphone=(), geolocation=(), payment=(), usb=()');
    if (req.url.startsWith('/v1/')) reply.header('Cache-Control', 'no-store');
  });
  await app.register(helmet, {
    contentSecurityPolicy: {
      directives: {
        defaultSrc: ["'self'"],
        imgSrc: ["'self'", 'data:'],
        styleSrc: ["'self'", "'unsafe-inline'"],
        fontSrc: ["'self'"],
        connectSrc: ["'self'"],
        frameAncestors: ["'none'"],
      },
    },
    crossOriginEmbedderPolicy: false,
  });

  app.setErrorHandler((err, req, reply) => {
    if (err instanceof HttpError) return reply.code(err.status).send({ error: err.code, detail: err.detail });
    if (err.validation) return reply.code(400).send({ error: 'invalid_request', detail: err.message });
    if (err.code === '22P02') return reply.code(400).send({ error: 'invalid_request', detail: 'invalid identifier' });
    if (err.statusCode === 429) return reply.code(429).send({ error: 'rate_limited' });
    if (err.statusCode && err.statusCode < 500) return reply.code(err.statusCode).send({ error: err.code || 'bad_request', detail: err.message });
    req.log.error(err);
    return reply.code(500).send({ error: 'internal_error' });
  });

  authPlugin(app, { db });

  const ctx = { db, config, services, log };
  await app.register(authRoutes, ctx);
  await app.register(meRoutes, ctx);
  await app.register(sensorRoutes, ctx);
  await app.register(syncRoutes, ctx);
  await app.register(shareRoutes, ctx);
  await app.register(purchaseRoutes, ctx);
  await app.register(portalAuthRoutes, ctx);
  await app.register(staffRoutes, ctx);
  await app.register(clinicRoutes, ctx);

  app.get('/healthz', async () => {
    await db.query('select 1');
    return { ok: true };
  });

  // Public legal pages (store listings link here) and the portal web app.
  const legal = join(ROOT, 'public', 'legal');
  if (existsSync(legal)) {
    await app.register(fastifyStatic, { root: legal, prefix: '/legal/', decorateReply: false });
    // Short links for the store listings; the query (e.g. ?lang=ar) is kept.
    const keepQuery = (req) => (req.url.includes('?') ? req.url.slice(req.url.indexOf('?')) : '');
    app.get('/privacy', (req, reply) => reply.redirect('/legal/privacy.html' + keepQuery(req)));
    app.get('/terms', (req, reply) => reply.redirect('/legal/terms.html' + keepQuery(req)));
    app.get('/support', (req, reply) => reply.redirect('/legal/support.html' + keepQuery(req)));
    app.get('/delete-account', (req, reply) => reply.redirect('/legal/delete-account.html' + keepQuery(req)));
  }
  const portal = process.env.PORTAL_DIR || join(ROOT, 'public', 'portal');
  if (existsSync(join(portal, 'index.html'))) {
    await app.register(fastifyStatic, { root: portal, prefix: '/portal/', decorateReply: true });
    app.setNotFoundHandler((req, reply) => {
      if (req.method === 'GET' && req.url.startsWith('/portal/')) return reply.sendFile('index.html', portal);
      return reply.code(404).send({ error: 'not_found' });
    });
    app.get('/', (req, reply) => reply.redirect('/portal/'));
  }

  return app;
}
