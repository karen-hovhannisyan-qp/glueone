import { useState } from 'react';
import { Link, useNavigate, useParams, useSearchParams } from 'react-router-dom';

import { Badge, Empty, ErrorNote, Field, Icon, Loading, Note, Page, Panel, Segments, useLoad } from '../components/ui.jsx';
import { api, qs } from '../lib/api.js';
import { date, dateTime } from '../lib/format.js';
import { useI18n } from '../lib/i18n.jsx';
import { Pager, sensorTone } from './Users.jsx';

const STATUSES = ['in_stock', 'assigned', 'paired', 'ended', 'blocked'];

/** Parses pasted CSV or plain lines: "serial[,batch[,notes]]". The 12-character box code (a4…) also works. */
function parseRows(text, defaultBatch) {
  return text.split(/\r?\n/).map((l) => l.trim()).filter(Boolean)
    .filter((l) => !/^serial\b/i.test(l))
    .map((l) => {
      const [serial, batch, ...rest] = l.split(/[,;\t]/).map((s) => s.trim());
      return { serial, batch: batch || defaultBatch || undefined, notes: rest.join(', ') || undefined };
    });
}

export function Sensors() {
  const { t, lang } = useI18n();
  const nav = useNavigate();
  const [params, setParams] = useSearchParams();
  const status = params.get('status') || '';
  const [q, setQ] = useState('');
  const [page, setPage] = useState(0);
  const [importing, setImporting] = useState(false);
  const { data, error, loading, reload } = useLoad(() => api(`/portal/sensors${qs({ status, q, page })}`), [status, q, page]);

  const counts = data?.counts || {};
  const total = Object.values(counts).reduce((a, b) => a + b, 0);
  return (
    <Page title={t('nav_sensors')} subtitle={t('sensors_intro')} actions={<button className="btn btn-primary" onClick={() => setImporting(!importing)}>{t('import_sensors')}</button>}>
      {importing ? <ImportPanel onDone={() => { setImporting(false); reload(); }} /> : null}
      <div className="toolbar">
        <input type="search" placeholder={t('search_sensors')} aria-label={t('search_sensors')} value={q} onChange={(e) => { setQ(e.target.value); setPage(0); }} dir="ltr" />
        <Segments label={t('status')} value={status} onChange={(v) => { setParams(v ? { status: v } : {}); setPage(0); }}
          options={[{ value: '', label: t('all'), count: total }, ...STATUSES.map((s) => ({ value: s, label: t(`sensor_${s}`), count: counts[s] || 0 }))]} />
      </div>
      <ErrorNote error={error} />
      <Panel>
        {loading && !data ? <Loading /> : data?.sensors.length ? (
          <div className="table-wrap">
            <table className="table">
              <thead><tr><th>{t('serial')}</th><th>{t('batch')}</th><th>{t('status')}</th><th>{t('user_or_clinic')}</th><th>{t('paired')}</th><th>{t('ends')}</th><th>{t('verification')}</th></tr></thead>
              <tbody>
                {data.sensors.map((s) => (
                  <tr key={s.serial} className="clickable" onClick={() => nav(`/sensors/${s.serial}`)}>
                    <td className="tabular"><Link to={`/sensors/${s.serial}`}>{s.serial}</Link></td>
                    <td>{s.batch || '—'}</td>
                    <td><Badge tone={sensorTone(s.status)}>{t(`sensor_${s.status}`)}</Badge></td>
                    <td dir="ltr" className="cell-start">{s.userEmail || s.assignedEmail || s.clinicName || '—'}</td>
                    <td>{date(lang, s.pairedAt)}</td>
                    <td>{date(lang, s.endedAt || s.expiresAt)}</td>
                    <td>{s.ssnStatus ? <Badge tone={s.ssnStatus === 'failed' ? 'danger' : s.ssnStatus === 'pending' ? 'warn' : 'good'}>{t(`ssn_${s.ssnStatus}`)}</Badge> : '—'}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        ) : <Empty>{t('no_results')}</Empty>}
        <Pager page={page} setPage={setPage} hasMore={data?.hasMore} />
      </Panel>
    </Page>
  );
}

function ImportPanel({ onDone }) {
  const { t } = useI18n();
  const [text, setText] = useState('');
  const [batch, setBatch] = useState('');
  const [result, setResult] = useState(null);
  const [error, setError] = useState(null);
  const rows = parseRows(text, batch);

  async function readFile(e) {
    const f = e.target.files?.[0];
    if (f) setText(await f.text());
  }
  async function submit(e) {
    e.preventDefault();
    setError(null);
    try {
      setResult(await api('/portal/sensors/import', { method: 'POST', body: { rows } }));
    } catch (err) {
      setError(err);
    }
  }
  return (
    <Panel title={t('import_sensors')}>
      <form onSubmit={submit} className="stack">
        <p className="muted">{t('import_help')}</p>
        <div className="grid-2">
          <Field label={t('batch')} hint={t('batch_hint')}><input value={batch} onChange={(e) => setBatch(e.target.value)} dir="ltr" /></Field>
          <Field label={t('csv_file')}><input type="file" accept=".csv,.txt" onChange={readFile} /></Field>
        </div>
        <Field label={t('serials')}><textarea rows="6" value={text} onChange={(e) => setText(e.target.value)} dir="ltr" placeholder={'5221041971\na45221041972,B-2026-11'} /></Field>
        <ErrorNote error={error} />
        {result ? (
          <Note tone={result.invalid.length ? 'warn' : 'good'}>
            {t('import_result', { a: result.added, s: result.skipped, i: result.invalid.length })}
            {result.invalid.length ? <span dir="ltr"> {result.invalid.slice(0, 10).join(', ')}</span> : null}
          </Note>
        ) : null}
        <div className="row-actions">
          <button className="btn btn-primary" disabled={!rows.length}>{t('import_n', { n: rows.length })}</button>
          <button type="button" className="btn btn-quiet" onClick={onDone}>{t('close')}</button>
        </div>
      </form>
    </Panel>
  );
}

export function SensorDetail() {
  const { serial } = useParams();
  const { t, lang } = useI18n();
  const { data, error, reload } = useLoad(() => api(`/portal/sensors/${serial}`), [serial]);
  const [assign, setAssign] = useState('');
  const [notes, setNotes] = useState(null);
  const [actionError, setActionError] = useState(null);
  const [msg, setMsg] = useState(null);

  async function patch(body, done) {
    setActionError(null);
    setMsg(null);
    try {
      await api(`/portal/sensors/${serial}`, { method: 'PATCH', body });
      setMsg(done);
      await reload();
    } catch (e) {
      setActionError(e);
    }
  }

  if (error) return <Page title={serial}><ErrorNote error={error} /></Page>;
  if (!data) return <Page title={serial}><Loading /></Page>;
  const s = data.sensor;
  const editable = s.status !== 'paired' && s.status !== 'ended';
  return (
    <Page title={<span dir="ltr">{s.serial}</span>} subtitle={t('sensor_box_code', { c: `a4${s.serial}` })} actions={<Link className="btn btn-quiet" to="/sensors"><Icon name="back" size={16} />{t('all_sensors')}</Link>}>
      {msg ? <Note tone="good">{msg}</Note> : null}
      <ErrorNote error={actionError} />
      <div className="grid-2">
        <Panel title={t('details')}>
          <dl className="kv">
            <dt>{t('status')}</dt><dd><Badge tone={sensorTone(s.status)}>{t(`sensor_${s.status}`)}</Badge></dd>
            <dt>{t('batch')}</dt><dd>{s.batch || '—'}</dd>
            <dt>{t('user')}</dt><dd dir="ltr" className="cell-start">{s.userEmail || '—'}</dd>
            <dt>{t('paired')}</dt><dd>{dateTime(lang, s.pairedAt)}</dd>
            <dt>{t('ends')}</dt><dd>{dateTime(lang, s.endedAt || s.expiresAt)}</dd>
            <dt>{t('verification')}</dt><dd>{s.ssnStatus ? t(`ssn_${s.ssnStatus}`) : '—'}{s.ssnCheckedAt ? <span className="muted small"> {dateTime(lang, s.ssnCheckedAt)}</span> : null}</dd>
            <dt>{t('added')}</dt><dd>{dateTime(lang, s.createdAt)}</dd>
          </dl>
        </Panel>
        <Panel title={t('manage')}>
          {editable ? (
            <div className="stack">
              <form className="inline-form" onSubmit={(e) => { e.preventDefault(); patch({ assignedEmail: assign || null }, t('assigned_done')); }}>
                <Field label={t('reserve_for')} hint={t('reserve_hint')}><input type="email" value={assign} onChange={(e) => setAssign(e.target.value)} dir="ltr" /></Field>
                <button className="btn btn-quiet">{t('save')}</button>
              </form>
              {s.status === 'blocked'
                ? <button className="btn btn-quiet" onClick={() => patch({ status: 'in_stock' }, t('unblocked_done'))}>{t('unblock')}</button>
                : <button className="btn btn-quiet btn-danger" onClick={() => patch({ status: 'blocked' }, t('blocked_done'))}>{t('block')}</button>}
            </div>
          ) : <p className="muted">{t('sensor_in_use_note')}</p>}
          <form className="stack" onSubmit={(e) => { e.preventDefault(); patch({ notes: notes ?? s.notes ?? '' }, t('saved')); }}>
            <Field label={t('notes')}><textarea rows="3" value={notes ?? s.notes ?? ''} onChange={(e) => setNotes(e.target.value)} /></Field>
            <button className="btn btn-quiet">{t('save_notes')}</button>
          </form>
        </Panel>
      </div>
      <Panel title={t('verification_log')}>
        {data.ssnLog.length ? (
          <table className="table">
            <thead><tr><th>{t('time')}</th><th>{t('step')}</th><th>{t('result')}</th></tr></thead>
            <tbody>{data.ssnLog.map((l, i) => <tr key={i}><td>{dateTime(lang, l.at)}</td><td>{t(`ssn_op_${l.op}`)}</td><td>{l.ok ? <Badge tone="good">{t('ok')}</Badge> : <Badge tone="danger">{t('failed')}</Badge>}</td></tr>)}</tbody>
          </table>
        ) : <Empty>{t('no_verification_yet')}</Empty>}
      </Panel>
    </Page>
  );
}
