// Entry point: node src/server.js
import { buildApp, createServices } from './app.js';
import { checkProductionConfig, loadConfig } from './config.js';
import { createDb } from './db.js';
import { hashPassword } from './security.js';
import { DEMO_ACCOUNTS, DEMO_PASSWORD, DEMO_TOTP, seedDemo } from './services/demoSeed.js';

const config = loadConfig();
const db = createDb(config.databaseUrl);
await db.migrate();

const logger = { level: process.env.LOG_LEVEL || 'info', redact: ['req.headers.authorization', 'req.headers.cookie'] };
const app = await buildApp({ config, db, services: (log) => createServices(config, db, log), logger });
const services = app.services;
if (config.production) for (const p of checkProductionConfig(config)) app.log.warn(p);

// Local preview and staging: demo data on the first start (only when the database is empty).
if (config.seedDemoOnEmpty && (await seedDemo(db, config))) {
  app.log.warn(`demo data created: portal ${DEMO_ACCOUNTS.portal.join(', ')} / password "${DEMO_PASSWORD}" / authenticator secret ${DEMO_TOTP}`);
}

// First start: create the admin account from BOOTSTRAP_ADMIN_EMAIL / BOOTSTRAP_ADMIN_PASSWORD.
if (config.bootstrapAdminEmail && config.bootstrapAdminPassword) {
  const exists = await db.one("select 1 from users where role = 'admin' limit 1");
  if (!exists) {
    await db.query(
      "insert into users (email, password_hash, name, role, must_change_password) values ($1, $2, 'Administrator', 'admin', true) on conflict do nothing",
      [config.bootstrapAdminEmail.toLowerCase(), await hashPassword(config.bootstrapAdminPassword)],
    );
    app.log.info(`created admin ${config.bootstrapAdminEmail}`);
  }
}

services.alerts.start();
services.demoFeed.start();
await app.listen({ port: config.port, host: config.host });

for (const sig of ['SIGINT', 'SIGTERM']) {
  process.on(sig, async () => {
    services.alerts.stop();
    services.demoFeed.stop();
    await app.close();
    await db.end();
    process.exit(0);
  });
}
