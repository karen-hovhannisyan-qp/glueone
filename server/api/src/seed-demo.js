// Fills an EMPTY database with demo data (see services/demoSeed.js).
// Usage: DATABASE_URL=... SENSOR_KEY_SECRET=... node src/seed-demo.js     Never run against production.
import { loadConfig } from './config.js';
import { createDb } from './db.js';
import { DEMO_ACCOUNTS, DEMO_PASSWORD, DEMO_TOTP, seedDemo } from './services/demoSeed.js';

const config = loadConfig();
const db = createDb(config.databaseUrl);
await db.migrate();
if (!(await seedDemo(db, config))) {
  console.error('The database already has users. The demo seed only runs on an empty database.');
  process.exit(1);
}
console.log(`Demo data created.
Portal: /portal/   password for every account: ${DEMO_PASSWORD}
  ${DEMO_ACCOUNTS.portal.join('    ')}
  Authenticator secret for all portal accounts: ${DEMO_TOTP}
App accounts: ${DEMO_ACCOUNTS.app.join(', ')}`);
await db.end();
