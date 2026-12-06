// Sensors from the app's side: activation before pairing, pairing/ending reports, key backup, SSN verification.
import { HttpError, SERIAL_RE, SSN_RE, msToDate } from '../http.js';

const serialParam = { type: 'object', required: ['serial'], properties: { serial: { type: 'string', pattern: '^[0-9]{10}$' } } };

export default async function sensorRoutes(app, { db, config, services }) {
  async function mine(req) {
    const s = await db.one('select * from sensors where serial = $1', [req.params.serial]);
    if (!s || s.user_id !== req.user.id) throw new HttpError(404, 'sensor_not_found');
    return s;
  }

  /** Called before pairing. Checks stock status; creates the stock row when activation isn't enforced. */
  app.post('/v1/sensors/activate', {
    config: { rateLimit: { max: 20, timeWindow: '1 minute' } },
    preHandler: app.auth,
    schema: { body: { type: 'object', required: ['serial'], properties: { serial: { type: 'string' } } } },
  }, async (req) => {
    const serial = String(req.body.serial).trim();
    if (!SERIAL_RE.test(serial)) throw new HttpError(400, 'invalid_serial');
    let s = await db.one('select * from sensors where serial = $1', [serial]);
    if (!s) {
      if (config.activationRequired) throw new HttpError(404, 'unknown_sensor');
      s = await db.one("insert into sensors (serial, status, batch) values ($1, 'in_stock', 'unregistered') on conflict (serial) do update set serial = excluded.serial returning *", [serial]);
    }
    if (s.status === 'blocked') throw new HttpError(403, 'sensor_blocked');
    if (s.assigned_user_id && s.assigned_user_id !== req.user.id) throw new HttpError(409, 'sensor_assigned_elsewhere');
    if ((s.status === 'paired' || s.status === 'ended') && s.user_id && s.user_id !== req.user.id) throw new HttpError(409, 'sensor_already_used');
    if (s.status === 'ended') throw new HttpError(409, 'sensor_already_used');
    return { ok: true, serial };
  });

  app.post('/v1/sensors/:serial/paired', {
    preHandler: app.auth,
    schema: {
      params: serialParam,
      body: { type: 'object', required: ['pairedAtMs'], properties: { ssn: { type: 'string' }, pairedAtMs: { type: 'number' }, expiresAtMs: { type: 'number' } } },
    },
  }, async (req) => {
    const s = await db.one('select * from sensors where serial = $1', [req.params.serial]);
    if (!s) throw new HttpError(404, 'sensor_not_found');
    if (s.status === 'blocked') throw new HttpError(403, 'sensor_blocked');
    if (s.user_id && s.user_id !== req.user.id && s.status !== 'in_stock') throw new HttpError(409, 'sensor_already_used');
    const ssn = req.body.ssn && SSN_RE.test(req.body.ssn) ? req.body.ssn : null;
    await db.query(
      `update sensors set status = 'paired', user_id = $2, ssn = coalesce($3, ssn), ssn_status = coalesce(ssn_status, 'pending'),
         paired_at = $4, expires_at = $5, updated_at = now() where id = $1`,
      [s.id, req.user.id, ssn, msToDate(req.body.pairedAtMs, 'pairedAtMs'), req.body.expiresAtMs ? msToDate(req.body.expiresAtMs, 'expiresAtMs') : null],
    );
    return { ok: true };
  });

  app.post('/v1/sensors/:serial/ended', {
    preHandler: app.auth,
    schema: { params: serialParam, body: { type: 'object', properties: { reason: { type: 'string', maxLength: 60 }, endedAtMs: { type: 'number' } } } },
  }, async (req) => {
    const s = await mine(req);
    await db.query("update sensors set status = 'ended', ended_at = $2, end_reason = $3, updated_at = now() where id = $1",
      [s.id, req.body.endedAtMs ? msToDate(req.body.endedAtMs) : new Date(), req.body.reason || 'user']);
    await db.query('delete from sensor_keys where sensor_id = $1', [s.id]);
    return { ok: true };
  });

  // ---- Pairing-key backup. The app sends the keys right after pairing; the server stores them encrypted.

  app.put('/v1/sensors/:serial/keys', {
    preHandler: app.auth,
    schema: { params: serialParam, body: { type: 'object', required: ['keys'], properties: { keys: { type: 'object' } } } },
  }, async (req) => {
    const ent = await services.entitlementFor(req.user.id);
    if (!ent.plan.features.cloudBackup) throw new HttpError(402, 'plan_required');
    const s = await mine(req);
    const json = JSON.stringify(req.body.keys);
    if (json.length > 8192) throw new HttpError(413, 'keys_too_large');
    const blob = services.secretbox.seal(json, `${s.serial}:${req.user.id}`);
    await db.query(
      `insert into sensor_keys (sensor_id, user_id, blob) values ($1, $2, $3)
       on conflict (sensor_id) do update set user_id = excluded.user_id, blob = excluded.blob, updated_at = now()`,
      [s.id, req.user.id, blob],
    );
    return { ok: true };
  });

  /** For restoring on a new phone: keys of the user's sensors that are still running. */
  app.get('/v1/sensors/keys', { preHandler: app.auth }, async (req) => {
    const { rows } = await db.query(
      `select s.serial, s.paired_at, s.expires_at, k.blob from sensor_keys k join sensors s on s.id = k.sensor_id
        where k.user_id = $1 and s.status = 'paired' and (s.expires_at is null or s.expires_at > now())
        order by s.paired_at desc`,
      [req.user.id],
    );
    return {
      sensors: rows.map((r) => ({
        serial: r.serial,
        pairedAt: r.paired_at,
        expiresAt: r.expires_at,
        keys: JSON.parse(services.secretbox.open(r.blob, `${r.serial}:${req.user.id}`)),
      })),
    };
  });

  app.get('/v1/sensors', { preHandler: app.auth }, async (req) => {
    const { rows } = await db.query(
      'select serial, status, paired_at, expires_at, ended_at, end_reason, ssn_status from sensors where user_id = $1 order by paired_at desc nulls last limit 100',
      [req.user.id],
    );
    return { sensors: rows.map((r) => ({ serial: r.serial, status: r.status, pairedAt: r.paired_at, expiresAt: r.expires_at, endedAt: r.ended_at, endReason: r.end_reason, ssnStatus: r.ssn_status })) };
  });

  // ---- SSN verification with Yuwell (SSN interface doc). This server's IP must be whitelisted by Yuwell.

  const serialFromSn = (sn) => (typeof sn === 'string' && /^Anytime[0-9]{10}$/.test(sn) ? sn.slice(7) : null);

  app.post('/v1/ssn/check', {
    preHandler: app.auth,
    config: { rateLimit: { max: 30, timeWindow: '1 minute' } },
    schema: { body: { type: 'object', required: ['ssn'], properties: { ssn: { type: 'string' }, sn: { type: ['string', 'null'] }, contact: { type: ['string', 'null'] } } } },
  }, async (req) => {
    const ssn = req.body.ssn.trim().toUpperCase();
    if (!SSN_RE.test(ssn)) throw new HttpError(400, 'invalid_request', 'ssn must be 21 characters [0-9A-Z]');
    const sn = serialFromSn(req.body.sn) ? req.body.sn : undefined;
    const contact = (req.body.contact || req.user.email || '').slice(0, 120) || undefined;
    let r;
    try {
      r = await services.yuwell.querySsn({ krCode: ssn, telOrEmail: contact, sn });
    } catch (e) {
      await db.query("insert into ssn_log (user_id, serial, op, ok, detail) values ($1, $2, 'check', false, $3)", [req.user.id, serialFromSn(sn), { error: e.message }]);
      throw new HttpError(e.status || 502, 'yuwell_unavailable', e.message);
    }
    const out = {
      isSuccess: r.isSuccess === true,
      haveNewCode: r.haveNewCode === true,
      newKrCode: r.haveNewCode === true && typeof r.newKrCode === 'string' ? r.newKrCode : undefined,
      detail: r.detail,
    };
    await db.query("insert into ssn_log (user_id, serial, op, ok, detail) values ($1, $2, 'check', $3, $4)", [req.user.id, serialFromSn(sn), out.isSuccess, out]);
    const serial = serialFromSn(sn);
    if (serial) await db.query('update sensors set ssn_checked_at = now(), updated_at = now() where serial = $1 and user_id = $2', [serial, req.user.id]);
    return out;
  });

  app.post('/v1/ssn/report', {
    preHandler: app.auth,
    schema: {
      body: {
        type: 'object',
        required: ['oldKrCode', 'updateResult'],
        properties: { oldKrCode: { type: 'string' }, newKrCode: { type: ['string', 'null'] }, updateResult: { type: 'boolean' }, detail: { type: ['string', 'null'] }, serial: { type: ['string', 'null'] } },
      },
    },
  }, async (req) => {
    const oldKrCode = req.body.oldKrCode.trim().toUpperCase();
    const newKrCode = req.body.newKrCode ? req.body.newKrCode.trim().toUpperCase() : undefined;
    if (!SSN_RE.test(oldKrCode)) throw new HttpError(400, 'invalid_request', 'oldKrCode must be 21 characters [0-9A-Z]');
    if (req.body.updateResult && (!newKrCode || !SSN_RE.test(newKrCode))) throw new HttpError(400, 'invalid_request', 'newKrCode required when updateResult is true');
    let r;
    try {
      r = await services.yuwell.submitResult({ updateResult: req.body.updateResult, oldKrCode, newKrCode, detail: req.body.detail });
    } catch (e) {
      throw new HttpError(e.status || 502, 'yuwell_unavailable', e.message);
    }
    const serial = req.body.serial && SERIAL_RE.test(req.body.serial) ? req.body.serial : null;
    await db.query("insert into ssn_log (user_id, serial, op, ok, detail) values ($1, $2, 'report', $3, $4)", [req.user.id, serial, r.isSuccess === true, { updateResult: req.body.updateResult, changed: newKrCode && newKrCode !== oldKrCode }]);
    if (serial && r.isSuccess === true) {
      const status = newKrCode && newKrCode !== oldKrCode ? 'updated' : 'verified';
      await db.query('update sensors set ssn_status = $3, ssn = coalesce($4, ssn), ssn_checked_at = now(), updated_at = now() where serial = $1 and user_id = $2',
        [serial, req.user.id, status, newKrCode || null]);
    }
    return { isSuccess: r.isSuccess === true };
  });

  // The app checks the phone clock before pairing (SDK guide §3.4.1.1).
  app.get('/v1/time', async () => ({ nowMs: Date.now() }));
}
