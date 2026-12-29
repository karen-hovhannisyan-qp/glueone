// Cloud backup of readings and the meal/activity journal. Readings come from the SDK's native uploader.
import { HttpError, msToDate } from '../http.js';
import { assertHealthConsent, withHealthConsent } from '../services/consent.js';

const DAY = 86_400_000;

export default async function syncRoutes(app, { db, services, log }) {
  app.post('/v1/sync/readings', {
    preHandler: app.auth,
    bodyLimit: 2 * 1024 * 1024,
    schema: {
      body: {
        type: 'object',
        required: ['sensorSerial', 'readings'],
        properties: {
          sensorSerial: { type: 'string', pattern: '^[0-9]{10}$' },
          readings: {
            type: 'array',
            maxItems: 5000,
            items: {
              type: 'object',
              required: ['id', 't'],
              properties: { id: { type: 'integer', minimum: 0, maximum: 20000 }, t: { type: 'number' }, mgdl: { type: ['integer', 'null'], minimum: 20, maximum: 600 }, trend: { type: 'integer' }, error: { type: 'integer' } },
            },
          },
        },
      },
    },
  }, async (req) => {
    const rs = req.body.readings;
    if (!rs.length) {
      // A paused phone asks this way, without sending health data, whether consent has been given again.
      await assertHealthConsent(db, req.user.id);
      return { stored: 0 };
    }
    const ids = [], ts = [], vs = [], trends = [], errs = [];
    for (const r of rs) {
      ids.push(r.id);
      ts.push(msToDate(r.t, 't'));
      vs.push(r.mgdl ?? null);
      trends.push(r.trend ?? 0);
      errs.push(r.error ?? 0);
    }
    const res = await withHealthConsent(db, req.user.id, (tx, deletedBefore) => tx.query(
      `insert into readings (user_id, sensor_serial, glucose_id, t, mgdl, trend, error_code)
       select $1, $2, x.id, x.t, x.mgdl, x.trend, x.err
         from unnest($3::int[], $4::timestamptz[], $5::smallint[], $6::smallint[], $7::smallint[]) as x(id, t, mgdl, trend, err)
        where $8::timestamptz is null or x.t > $8
       on conflict (user_id, sensor_serial, glucose_id) do update
         set t = excluded.t, mgdl = excluded.mgdl, trend = excluded.trend, error_code = excluded.error_code`,
      [req.user.id, req.body.sensorSerial, ids, ts, vs, trends, errs, deletedBefore],
    ));
    try {
      await services.alerts.onUpload(req.user.id);
    } catch (e) {
      log.warn({ err: e.message }, 'follower alert evaluation failed');
    }
    const last = rs.reduce((a, b) => (b.id > a.id ? b : a));
    return { stored: res.rowCount, lastId: last.id };
  });

  app.get('/v1/sync/readings', { preHandler: app.auth }, async (req) => {
    const to = req.query.to ? msToDate(req.query.to, 'to') : new Date();
    const ent = await services.entitlementFor(req.user.id);
    const earliest = Date.now() - ent.plan.features.historyDays * DAY;
    const from = new Date(Math.max(req.query.from ? msToDate(req.query.from, 'from').getTime() : to.getTime() - 14 * DAY, earliest));
    if (to - from > 31 * DAY) throw new HttpError(400, 'range_too_long', 'at most 31 days per request');
    const { rows } = await db.query(
      `select sensor_serial, glucose_id, t, mgdl, trend, error_code from readings
        where user_id = $1 and t between $2 and $3 order by t`,
      [req.user.id, from, to],
    );
    return { readings: rows.map((r) => ({ sensorSerial: r.sensor_serial, id: r.glucose_id, t: r.t.getTime(), mgdl: r.mgdl, trend: r.trend, error: r.error_code })) };
  });

  app.post('/v1/sync/journal', {
    preHandler: app.auth,
    schema: {
      body: {
        type: 'object',
        required: ['entries'],
        properties: {
          entries: {
            type: 'array',
            maxItems: 1000,
            items: {
              type: 'object',
              required: ['id', 'kind', 't', 'updatedAt'],
              properties: {
                id: { type: 'string', format: 'uuid' },
                kind: { type: 'string', enum: ['meal', 'activity', 'note'] },
                t: { type: 'number' },
                title: { type: 'string', maxLength: 200 },
                mealType: { type: ['integer', 'null'] },
                carbs: { type: ['integer', 'null'], minimum: 0, maximum: 1000 },
                minutes: { type: ['integer', 'null'], minimum: 0, maximum: 1440 },
                note: { type: ['string', 'null'], maxLength: 2000 },
                deleted: { type: 'boolean' },
                updatedAt: { type: 'number' },
              },
            },
          },
        },
      },
    },
  }, async (req) => {
    const stored = await withHealthConsent(db, req.user.id, async (tx, deletedBefore) => {
      let n = 0;
      // Always in the same order, so that uploads from two phones can't lock each other.
      for (const e of req.body.entries.toSorted((a, b) => (a.id < b.id ? -1 : 1))) {
        const updatedAt = msToDate(e.updatedAt, 'updatedAt');
        if (deletedBefore && updatedAt <= deletedBefore) continue;
        const r = await tx.query(
          `insert into journal (id, user_id, kind, t, title, meal_type, carbs, minutes, note, deleted, updated_at)
           values ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11)
           on conflict (user_id, id) do update set kind = excluded.kind, t = excluded.t, title = excluded.title,
             meal_type = excluded.meal_type, carbs = excluded.carbs, minutes = excluded.minutes, note = excluded.note,
             deleted = excluded.deleted, updated_at = excluded.updated_at
           where journal.updated_at < excluded.updated_at`,
          [e.id, req.user.id, e.kind, msToDate(e.t), e.title || '', e.mealType ?? null, e.carbs ?? null, e.minutes ?? null, e.note ?? null, e.deleted === true, updatedAt],
        );
        n += r.rowCount;
      }
      return n;
    });
    return { stored };
  });

  app.get('/v1/sync/journal', { preHandler: app.auth }, async (req) => {
    const since = req.query.since ? msToDate(req.query.since, 'since') : new Date(0);
    const { rows } = await db.query('select * from journal where user_id = $1 and updated_at > $2 order by updated_at limit 5000', [req.user.id, since]);
    return {
      entries: rows.map((e) => ({
        id: e.id, kind: e.kind, t: e.t.getTime(), title: e.title, mealType: e.meal_type, carbs: e.carbs, minutes: e.minutes, note: e.note, deleted: e.deleted, updatedAt: e.updated_at.getTime(),
      })),
    };
  });
}
