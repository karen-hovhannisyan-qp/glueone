import { useState } from 'react';
import { Link, useNavigate } from 'react-router-dom';

import { TirBar } from '../components/charts.jsx';
import { Empty, ErrorNote, Field, Loading, Note, Page, Panel, useLoad } from '../components/ui.jsx';
import { api } from '../lib/api.js';
import { ago, date, glucoseClass, pct, trendArrow } from '../lib/format.js';
import { useI18n } from '../lib/i18n.jsx';
import { useSession } from '../lib/session.jsx';

export function Patients() {
  const { t, lang } = useI18n();
  const nav = useNavigate();
  const { me } = useSession();
  const { data, error, reload } = useLoad(() => api('/portal/patients'), []);
  const [q, setQ] = useState('');

  const list = (data?.patients || []).filter((p) => !q || `${p.name} ${p.email} ${p.phone || ''}`.toLowerCase().includes(q.toLowerCase()));
  return (
    <Page title={t('nav_patients')} subtitle={t('patients_intro')}>
      <LinkPatient clinics={me.clinics} onLinked={reload} />
      <div className="toolbar">
        <input type="search" placeholder={t('search_patients')} aria-label={t('search_patients')} value={q} onChange={(e) => setQ(e.target.value)} />
      </div>
      <ErrorNote error={error} />
      <Panel>
        {!data ? <Loading /> : list.length ? (
          <div className="table-wrap">
            <table className="table">
              <thead>
                <tr>
                  <th>{t('patient')}</th><th className="num">{t('latest')}</th><th>{t('updated')}</th>
                  <th className="col-tir">{t('time_in_range_14d')}</th><th className="num">{t('average')}</th><th className="num">{t('below_70')}</th><th>{t('sensor_ends')}</th>
                </tr>
              </thead>
              <tbody>
                {list.map((p) => {
                  const d = p.days14;
                  const stale = !p.latest || Date.now() - p.latest.t > 3_600_000;
                  return (
                    <tr key={p.id} className="clickable" onClick={() => nav(`/patients/${p.id}`)}>
                      <td>
                        <Link to={`/patients/${p.id}`}>{p.name || p.email}</Link>
                        <span className="muted small block">{p.diabetesType ? t(`dt_${p.diabetesType}`) : ''}</span>
                      </td>
                      <td className="num">
                        {p.latest ? <span className={`glucose ${glucoseClass(p.latest.mgdl)}`}>{p.latest.mgdl} <span aria-hidden="true">{trendArrow(p.latest.trend)}</span></span> : '—'}
                      </td>
                      <td className={stale ? 'warn-text' : ''}>{p.consentWithdrawn ? t('consent_withdrawn') : p.latest ? ago(lang, p.latest.t) : t('no_data')}</td>
                      <td className="col-tir">
                        {d ? (
                          <div className="tir-cell">
                            <TirBar ranges={{ veryLow: d.veryLow, low: d.below - d.veryLow, inRange: d.inRange, high: Math.max(0, 100 - d.inRange - d.below), veryHigh: 0 }} label={t('tir_aria', { n: d.inRange })} />
                            <span className="num" dir="ltr">{pct(d.inRange)}</span>
                          </div>
                        ) : '—'}
                      </td>
                      <td className="num">{d ? d.mean : '—'}</td>
                      <td className={`num ${d && d.below >= 4 ? 'danger-text' : ''}`}><span dir="ltr">{d ? pct(d.below, 1) : '—'}</span></td>
                      <td>{date(lang, p.sensorExpires)}</td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        ) : <Empty>{q ? t('no_results') : t('no_patients')}</Empty>}
      </Panel>
    </Page>
  );
}

function LinkPatient({ clinics, onLinked }) {
  const { t } = useI18n();
  const [code, setCode] = useState('');
  const [clinicId, setClinicId] = useState(clinics?.[0]?.id || '');
  const [done, setDone] = useState(null);
  const [error, setError] = useState(null);

  async function submit(e) {
    e.preventDefault();
    setError(null);
    setDone(null);
    try {
      const r = await api('/portal/patients/link', { method: 'POST', body: { code, clinicId: clinicId || undefined } });
      setDone(r.patient);
      setCode('');
      onLinked();
    } catch (err) {
      setError(err);
    }
  }
  if (!clinics?.length) return <Note tone="warn">{t('no_clinic_membership')}</Note>;
  return (
    <Panel title={t('add_patient')}>
      <form className="inline-form" onSubmit={submit}>
        <Field label={t('patient_code')} hint={t('patient_code_hint')}>
          <input required value={code} onChange={(e) => setCode(e.target.value.toUpperCase())} dir="ltr" maxLength={12} autoComplete="off" className="code-input" />
        </Field>
        {clinics.length > 1 ? (
          <Field label={t('clinic')}><select value={clinicId} onChange={(e) => setClinicId(e.target.value)}>{clinics.map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}</select></Field>
        ) : null}
        <button className="btn btn-primary">{t('add_patient')}</button>
      </form>
      <ErrorNote error={error} />
      {done ? <Note tone="good">{t('patient_added', { n: done.name })}</Note> : null}
    </Panel>
  );
}
