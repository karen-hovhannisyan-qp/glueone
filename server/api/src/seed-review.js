// Creates (or refreshes) the accounts for App Store and Google Play review on any database, production included:
//   REVIEW_EMAIL=review@yourdomain REVIEW_PASSWORD='...' DEMO_PATIENT_EMAIL=demo@yourdomain node src/seed-review.js
// Then set DEMO_FEED_EMAILS=demo@yourdomain on the server so the demo person gets live simulated readings, and give
// REVIEW_EMAIL / REVIEW_PASSWORD to the stores (App Review notes, Play Console "App access").
import { loadConfig } from './config.js';
import { createDb } from './db.js';
import { setupReviewAccounts } from './services/reviewAccounts.js';

const { REVIEW_EMAIL, REVIEW_PASSWORD, DEMO_PATIENT_EMAIL } = process.env;
if (!REVIEW_EMAIL || !REVIEW_PASSWORD || !DEMO_PATIENT_EMAIL || REVIEW_PASSWORD.length < 10) {
  console.error('Set REVIEW_EMAIL, REVIEW_PASSWORD (10+ characters) and DEMO_PATIENT_EMAIL.');
  process.exit(1);
}
const config = loadConfig();
const db = createDb(config.databaseUrl);
await db.migrate();
const { demo, reviewer } = await setupReviewAccounts(db, {
  reviewerEmail: REVIEW_EMAIL,
  reviewerPassword: REVIEW_PASSWORD,
  demoEmail: DEMO_PATIENT_EMAIL,
  consentVersion: config.consentVersion,
});
console.log(`Review account ${reviewer.email} follows ${demo.email}.
Set DEMO_FEED_EMAILS=${demo.email} on the server for live demo readings.`);
await db.end();
