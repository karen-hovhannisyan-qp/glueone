// Follower alerts: when a patient's phone uploads readings, family members who follow them with alerts on get a
// push for urgent low, low and (if the patient set one) high glucose, and a "no new readings" push after silence.
// Nothing is sent or stored for a patient who has withdrawn consent to health data.
import { t } from './i18n.js';

const MIN = 60_000;
const URGENT_LOW = 55;
// Minimum gap between two pushes of the same kind.
const REPEAT = { urgent_low: 15 * MIN, low: 30 * MIN, high: 60 * MIN };
const SEVERITY = { urgent_low: 3, low: 2, high: 1 };

export function createAlerts({ db, push, config, log = console, now = () => Date.now() }) {
  async function followers(ownerId) {
    const { rows } = await db.query(
      `select s.follower_id, u.language from shares s join users u on u.id = s.follower_id
         join users o on o.id = s.owner_id and o.health_consent_withdrawn_at is null
        where s.owner_id = $1 and s.kind = 'follower' and s.status = 'active' and s.alerts and u.disabled_at is null`,
      [ownerId],
    );
    return rows;
  }

  async function notify(ownerId, ownerName, kind, args, urgent) {
    const list = await followers(ownerId);
    let n = 0;
    for (const f of list) {
      n += await push.sendToUser(f.follower_id, {
        title: t(f.language, `${kind}_title`, { name: ownerName }),
        body: t(f.language, `${kind}_body`, { ...args, trend: t(f.language, `trend_${args.trendWord || 'steady'}`) }),
        urgent,
        data: { type: 'follower_alert', kind, ownerId },
      });
    }
    return n;
  }

  // The consent is checked again here: it can be withdrawn while the pushes are being sent.
  async function record(ownerId, kind, mgdl, notified) {
    await db.query(
      `insert into alert_events (user_id, kind, mgdl, notified)
       select id, $2, $3, $4 from users where id = $1 and health_consent_withdrawn_at is null for share`,
      [ownerId, kind, mgdl, notified],
    );
  }

  /** Called after every readings upload. */
  async function onUpload(ownerId) {
    const latest = await db.one('select t, mgdl, trend from readings where user_id = $1 and mgdl is not null order by t desc limit 1', [ownerId]);
    if (!latest || now() - new Date(latest.t).getTime() > 15 * MIN) return null;
    const owner = await db.one('select name, alert_settings from users where id = $1 and health_consent_withdrawn_at is null', [ownerId]);
    if (!owner) return null;
    const s = owner.alert_settings || {};
    const low = Number(s.lowMgdl) || 70;
    const high = Number(s.highMgdl) || 0;
    const v = latest.mgdl;
    const kind = v < URGENT_LOW ? 'urgent_low' : v < low ? 'low' : high > 0 && v > high ? 'high' : null;
    if (!kind) return null;

    const recent = await db.query(
      `select kind, at from alert_events where user_id = $1 and at > to_timestamp($2 / 1000.0)`,
      [ownerId, now() - REPEAT.low],
    );
    const blocked = recent.rows.some((r) => SEVERITY[r.kind] >= SEVERITY[kind] && now() - new Date(r.at).getTime() < REPEAT[kind]);
    if (blocked) return null;

    const trendWord = latest.trend < 0 ? 'falling' : latest.trend > 0 ? 'rising' : 'steady';
    const n = await notify(ownerId, owner.name || 'Glu-One', kind, { v, trendWord }, kind !== 'high');
    await record(ownerId, kind, v, n);
    return { kind, notified: n };
  }

  /** Periodic: followers hear about a patient whose phone stopped uploading. */
  async function checkSignalLoss() {
    const minutes = config.alerts.followerSignalLossMinutes;
    const { rows } = await db.query(
      `select u.id, u.name, s.since
         from users u
         left join lateral (select t from readings where user_id = u.id order by t desc limit 1) r on true
         -- Someone who has just given consent again gets the same time to send the first reading.
         cross join lateral (select greatest(r.t, u.consent_at) as since) s
        where exists (select 1 from shares s where s.owner_id = u.id and s.kind = 'follower' and s.status = 'active' and s.alerts)
          and u.health_consent_withdrawn_at is null
          and s.since < to_timestamp($1 / 1000.0) and s.since > to_timestamp($2 / 1000.0)
          -- After a long pause the last reading is old: only a running sensor, past its warm-up, should be sending.
          -- Without one, the family hears once about each last reading, also if consent is given again after that.
          and ((r.t > to_timestamp($2 / 1000.0) and not exists (
            select 1 from alert_events a where a.user_id = u.id and a.kind = 'no_data' and a.at > r.t)) or exists (
            select 1 from sensors x where x.user_id = u.id and x.status = 'paired'
               and x.paired_at < to_timestamp($3 / 1000.0) and (x.expires_at is null or x.expires_at > to_timestamp($4 / 1000.0))))
          and not exists (select 1 from alert_events a where a.user_id = u.id and a.kind = 'no_data' and a.at > s.since)`,
      [now() - minutes * MIN, now() - 6 * 60 * MIN, now() - 120 * MIN, now()],
    );
    for (const r of rows) {
      const m = Math.round((now() - new Date(r.since).getTime()) / MIN);
      const n = await notify(r.id, r.name || 'Glu-One', 'no_data', { m }, false);
      await record(r.id, 'no_data', null, n);
    }
    return rows.length;
  }

  let timer = null;
  return {
    onUpload,
    checkSignalLoss,
    start(intervalMs = 5 * MIN) {
      timer = setInterval(() => checkSignalLoss().catch((e) => log.warn?.({ err: e.message }, 'signal-loss check failed')), intervalMs);
      timer.unref?.();
    },
    stop() {
      if (timer) clearInterval(timer);
    },
  };
}
