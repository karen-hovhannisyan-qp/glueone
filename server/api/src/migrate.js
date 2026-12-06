// node src/migrate.js: apply pending migrations and exit.
import { loadConfig } from './config.js';
import { createDb } from './db.js';

const db = createDb(loadConfig().databaseUrl);
await db.migrate();
await db.end();
console.log('migrations applied');
