import { readdirSync, readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

import pg from 'pg';

const MIGRATIONS = join(dirname(fileURLToPath(import.meta.url)), '..', 'migrations');

// Return int8/bigint as numbers (ids, counts) and timestamps as Date.
pg.types.setTypeParser(20, (v) => Number(v));

export function createDb(connectionString, { max = 10 } = {}) {
  const pool = new pg.Pool({ connectionString, max });

  async function query(text, params) {
    return pool.query(text, params);
  }

  async function one(text, params) {
    const r = await pool.query(text, params);
    return r.rows[0] || null;
  }

  async function tx(fn) {
    const client = await pool.connect();
    try {
      await client.query('begin');
      const out = await fn({
        query: (t, p) => client.query(t, p),
        one: async (t, p) => (await client.query(t, p)).rows[0] || null,
      });
      await client.query('commit');
      return out;
    } catch (e) {
      await client.query('rollback').catch(() => {});
      throw e;
    } finally {
      client.release();
    }
  }

  async function migrate() {
    await pool.query('create table if not exists schema_migrations (version int primary key, applied_at timestamptz not null default now())');
    const done = new Set((await pool.query('select version from schema_migrations')).rows.map((r) => r.version));
    const files = readdirSync(MIGRATIONS).filter((f) => /^\d+_.*\.sql$/.test(f)).sort();
    for (const f of files) {
      const version = Number(f.split('_')[0]);
      if (done.has(version)) continue;
      const sql = readFileSync(join(MIGRATIONS, f), 'utf8');
      await tx(async (t) => {
        await t.query(sql);
        await t.query('insert into schema_migrations (version) values ($1)', [version]);
      });
    }
  }

  return { pool, query, one, tx, migrate, end: () => pool.end() };
}
