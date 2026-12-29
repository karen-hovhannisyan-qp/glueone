// App Review demo feed: simulated readings, every 3 minutes, for the accounts in DEMO_FEED_EMAILS. Reviewers sign
// in with an account that follows such a demo person (src/seed-review.js) and see live data, trend arrows and
// family alerts without owning a sensor. Off unless DEMO_FEED_EMAILS is set.
import { glucoseAt, trendAt } from './demoModel.js';

const STEP = 3 * 60_000;
const DAY = 86_400_000;
export const DEMO_SERIAL = '0000000001';
const PROFILE = { base: 108, meal: 1.1, lowDay: 1 };

export function createDemoFeed({ db, alerts, config, log = console, now = () => Date.now() }) {
  let timer = null;

  async function tick() {
    if (!config.demoFeedEmails.length) return 0;
    let stored = 0;
    const users = await db.query('select id from users where lower(email) = any($1::text[]) and health_consent_withdrawn_at is null', [config.demoFeedEmails]);
    const end = Math.floor(now() / STEP) * STEP;
    for (const u of users.rows) {
      const last = await db.one('select max(t) as t from readings where user_id = $1 and sensor_serial = $2', [u.id, DEMO_SERIAL]);
      const from = Math.max(last?.t ? last.t.getTime() + STEP : 0, end - DAY);
      const ids = [], ts = [], vs = [], trends = [];
      for (let t = from; t <= end; t += STEP) {
        ids.push(Math.floor(t / STEP));
        ts.push(new Date(t));
        vs.push(glucoseAt(t, PROFILE));
        trends.push(trendAt(t, PROFILE));
      }
      if (!ids.length) continue;
      await db.query(
        `insert into readings (user_id, sensor_serial, glucose_id, t, mgdl, trend)
         select $1, $2, * from unnest($3::int[], $4::timestamptz[], $5::smallint[], $6::smallint[])
         on conflict (user_id, sensor_serial, glucose_id) do nothing`,
        [u.id, DEMO_SERIAL, ids, ts, vs, trends],
      );
      stored += ids.length;
      try {
        await alerts.onUpload(u.id);
      } catch (e) {
        log.warn({ err: e.message }, 'demo feed: follower alerts failed');
      }
    }
    return stored;
  }

  return {
    tick,
    start() {
      if (!config.demoFeedEmails.length || timer) return;
      log.info(`demo feed on for ${config.demoFeedEmails.length} account(s)`);
      const run = () => tick().catch((e) => log.warn({ err: e.message }, 'demo feed failed'));
      run();
      timer = setInterval(run, STEP);
      timer.unref?.();
    },
    stop() {
      if (timer) clearInterval(timer);
      timer = null;
    },
  };
}
