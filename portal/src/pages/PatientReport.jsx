// A patient's glucose report for doctors: the standard AGP-style summary plus a day-by-day view.
import { useMemo, useState } from 'react';
import { Link, useNavigate, useParams } from 'react-router-dom';

import { AgpChart, DayTrace, TirBar, TirLegend } from '../components/charts.jsx';
import { Empty, ErrorNote, Icon, Loading, Page, Panel, Segments, useLoad } from '../components/ui.jsx';
import { api, qs } from '../lib/api.js';
import { date, dateTime, dayLabel, pct, time } from '../lib/format.js';
import { useI18n } from '../lib/i18n.jsx';

const DAY = 86_400_000;
const TZ = -new Date().getTimezoneOffset();

function localMidnight(ms) {
  const d = new Date(ms);
  return new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime();
}

export function PatientReport() {
  const { id } = useParams();
  const { t, lang, rtl } = useI18n();
  const nav = useNavigate();
  const [days, setDays] = useState(14);
  const { data, error } = useLoad(() => api(`/portal/patients/${id}/summary${qs({ days, tz: TZ })}`), [id, days]);
  const [dayStart, setDayStart] = useState(() => localMidnight(Date.now()));
  const trace = useLoad(() => api(`/portal/patients/${id}/readings${qs({ from: dayStart, to: dayStart + DAY })}`), [id, dayStart]);

  async function unlink() {
    if (!window.confirm(t('remove_patient_q'))) return;
    await api(`/portal/patients/${id}`, { method: 'DELETE' });
    nav('/');
  }

  const meals = useMemo(() => (trace.data?.journal || []).filter((j) => j.kind === 'meal'), [trace.data]);

  const remove = <div className="no-print"><button className="btn btn-quiet btn-danger" onClick={unlink}>{t('remove_patient')}</button></div>;
  if (error) return <Page title={t('patient')}><ErrorNote error={error} />{error.code === 'consent_withdrawn' ? remove : null}</Page>;
  if (!data) return <Page title={t('patient')}><Loading /></Page>;
  const p = data.patient;
  const s = data.stats;
  const below = s ? s.timeInRanges.low + s.timeInRanges.veryLow : 0;
  const goals = s ? [
    [t('goal_in_range'), s.timeInRanges.inRange >= 70],
    [t('goal_below'), below < 4],
    [t('goal_very_low'), s.timeInRanges.veryLow < 1],
  ] : [];

  return (
    <Page
      title={p.name || p.email}
      subtitle={[p.diabetesType ? t(`dt_${p.diabetesType}`) : null, p.phone, p.email].filter(Boolean).join(rtl ? '، ' : ', ')}
      actions={
        <>
          <Link className="btn btn-quiet" to="/"><Icon name="back" size={16} />{t('all_patients')}</Link>
          <button className="btn btn-quiet" onClick={() => window.print()}><Icon name="print" size={16} />{t('print')}</button>
        </>
      }
    >
      <div className="toolbar no-print">
        <Segments label={t('period')} value={days} onChange={setDays} options={[7, 14, 30, 90].map((d) => ({ value: d, label: t('n_days', { n: d }) }))} />
        <span className="muted small">{date(lang, data.period.from)} – {date(lang, data.period.to)}</span>
      </div>

      {!s ? <Panel><Empty>{t('no_readings_period')}</Empty></Panel> : (
        <>
          <div className="report-top">
            <Panel title={t('time_in_ranges')}>
              <div className="tir-block">
                <TirBar ranges={s.timeInRanges} height={18} label={t('tir_aria', { n: Math.round(s.timeInRanges.inRange) })} />
                <TirLegend ranges={s.timeInRanges} />
              </div>
              <ul className="goals">
                {goals.map(([label, met]) => <li key={label} className={met ? 'met' : 'unmet'}><span aria-hidden="true">{met ? '✓' : '✗'}</span> {label}</li>)}
              </ul>
            </Panel>
            <Panel title={t('key_numbers')}>
              <dl className="figures figures-tight">
                <div><dt>{t('average')}</dt><dd>{s.mean}<span className="unit"> mg/dL</span></dd></div>
                <div><dt>{t('gmi')}</dt><dd>{s.gmi}%</dd></div>
                <div><dt>{t('variability')}</dt><dd className={s.cv > 36 ? 'warn-text' : ''}>{s.cv}%</dd><dd className="muted small">{s.cv > 36 ? t('cv_high') : t('cv_ok')}</dd></div>
                <div><dt>{t('sensor_active')}</dt><dd>{pct(s.coverage)}</dd></div>
                <div><dt>{t('lowest_highest')}</dt><dd dir="ltr">{s.min}–{s.max}</dd></div>
                <div><dt>{t('meals_logged')}</dt><dd>{data.mealsLogged}</dd></div>
              </dl>
              {data.sensor ? <p className="muted small">{t('current_sensor', { s: data.sensor.serial, d: date(lang, data.sensor.expiresAt) })}</p> : null}
            </Panel>
          </div>

          <Panel title={t('agp_title')}>
            <AgpChart agp={data.agp} />
            <p className="muted small">{t('agp_explainer')}</p>
          </Panel>

          <Panel title={t('daily_overview')}>
            <div className="table-wrap">
              <table className="table">
                <thead><tr><th>{t('day')}</th><th className="col-tir">{t('time_in_range')}</th><th className="num">{t('average')}</th><th className="num">{t('below_70')}</th><th className="num">{t('sensor_active')}</th></tr></thead>
                <tbody>
                  {data.daily.map((d) => {
                    const ms = new Date(`${d.date}T00:00:00`).getTime();
                    return (
                      <tr key={d.date} className={`clickable ${localMidnight(ms) === dayStart ? 'selected' : ''}`} onClick={() => setDayStart(localMidnight(ms))}>
                        <td>{dayLabel(lang, d.date)}</td>
                        <td className="col-tir"><div className="tir-cell"><TirBar ranges={{ low: d.below, inRange: d.inRange, high: Math.max(0, 100 - d.inRange - d.below) }} label={t('tir_aria', { n: d.inRange })} /><span className="num" dir="ltr">{pct(d.inRange)}</span></div></td>
                        <td className="num">{d.mean}</td>
                        <td className={`num ${d.below >= 4 ? 'danger-text' : ''}`}><span dir="ltr">{pct(d.below, 1)}</span></td>
                        <td className="num"><span dir="ltr">{pct(d.coverage)}</span></td>
                      </tr>
                    );
                  })}
                </tbody>
              </table>
            </div>
          </Panel>

          <Panel title={t('day_view', { d: date(lang, dayStart) })} actions={
            <div className="row-actions no-print">
              <button className="btn btn-quiet btn-small" onClick={() => setDayStart(dayStart - DAY)}>{t('previous_day')}</button>
              <button className="btn btn-quiet btn-small" disabled={dayStart + DAY > Date.now()} onClick={() => setDayStart(dayStart + DAY)}>{t('next_day')}</button>
            </div>
          }>
            {trace.data?.readings.length ? <DayTrace readings={trace.data.readings} journal={trace.data.journal} from={dayStart} to={dayStart + DAY} /> : trace.loading ? <Loading /> : <Empty>{t('no_readings_day')}</Empty>}
            {meals.length ? (
              <ul className="meal-list">
                {meals.map((m, i) => <li key={i}><span className="num">{time(lang, m.t)}</span> {t(`meal_${m.mealType ?? 3}`)}{m.title ? <span className="muted"> · {m.title}</span> : null}{m.carbs ? <span className="muted small"> {t('carbs_g', { g: m.carbs })}</span> : null}</li>)}
              </ul>
            ) : null}
          </Panel>
        </>
      )}

      <p className="muted small">{t('report_footer', { d: dateTime(lang, data.period.to) })}</p>
      {remove}
    </Page>
  );
}
