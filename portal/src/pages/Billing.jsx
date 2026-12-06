import { useState } from 'react';
import { Link } from 'react-router-dom';

import { Badge, Empty, ErrorNote, Field, Loading, Note, Page, Panel, Segments, useLoad } from '../components/ui.jsx';
import { api, qs } from '../lib/api.js';
import { date, dateTime } from '../lib/format.js';
import { useI18n } from '../lib/i18n.jsx';
import { isAdmin, useSession } from '../lib/session.jsx';
import { Pager } from './Users.jsx';

const TONE = { active: 'good', grace: 'warn', expired: 'neutral', revoked: 'danger' };

export function Subscriptions() {
  const { t, lang } = useI18n();
  const [status, setStatus] = useState('');
  const [page, setPage] = useState(0);
  const { data, error, reload } = useLoad(() => api(`/portal/subscriptions${qs({ status, page })}`), [status, page]);

  async function revoke(id) {
    await api(`/portal/subscriptions/${id}/revoke`, { method: 'POST', body: {} });
    reload();
  }
  return (
    <Page title={t('nav_subscriptions')} subtitle={t('subscriptions_intro')}>
      <div className="toolbar">
        <Segments label={t('status')} value={status} onChange={(v) => { setStatus(v); setPage(0); }}
          options={[{ value: '', label: t('all') }, ...['active', 'grace', 'expired', 'revoked'].map((s) => ({ value: s, label: t(`sub_${s}`) }))]} />
      </div>
      <ErrorNote error={error} />
      <Panel>
        {!data ? <Loading /> : data.subscriptions.length ? (
          <div className="table-wrap">
            <table className="table">
              <thead><tr><th>{t('email')}</th><th>{t('plan')}</th><th>{t('store')}</th><th>{t('status')}</th><th>{t('renews_or_ends')}</th><th>{t('updated')}</th><th /></tr></thead>
              <tbody>
                {data.subscriptions.map((s) => (
                  <tr key={s.id}>
                    <td dir="ltr" className="cell-start">{s.email || '—'}</td>
                    <td>{s.planId === 'plus' ? 'Glu-One Plus' : s.planId}</td>
                    <td>{t(`platform_${s.platform}`)}{s.environment === 'Sandbox' ? <> <Badge tone="neutral">{t('sandbox')}</Badge></> : null}</td>
                    <td><Badge tone={TONE[s.status]}>{t(`sub_${s.status}`)}</Badge></td>
                    <td>{date(lang, s.expiresAt)}{s.autoRenew === false ? <span className="muted small"> {t('wont_renew')}</span> : null}</td>
                    <td>{dateTime(lang, s.updatedAt)}</td>
                    <td className="cell-end">{s.platform === 'manual' && s.status === 'active' ? <button className="btn btn-quiet btn-small" onClick={() => revoke(s.id)}>{t('revoke')}</button> : null}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        ) : <Empty>{t('no_subscriptions')}</Empty>}
        <Pager page={page} setPage={setPage} hasMore={data?.hasMore} />
      </Panel>
      <p className="muted small">{t('store_managed_note')}</p>
    </Page>
  );
}

export function Plans() {
  const { t } = useI18n();
  const { me } = useSession();
  const { data, error, reload } = useLoad(() => api('/portal/plans'), []);
  if (error) return <Page title={t('nav_plans')}><ErrorNote error={error} /></Page>;
  if (!data) return <Page title={t('nav_plans')}><Loading /></Page>;
  return (
    <Page title={t('nav_plans')} subtitle={t('plans_intro')}>
      {data.plans.map((p) => <PlanEditor key={p.id} plan={p} editable={isAdmin(me)} onSaved={reload} />)}
    </Page>
  );
}

function PlanEditor({ plan, editable, onSaved }) {
  const { t } = useI18n();
  const [f, setF] = useState({
    name: plan.name,
    maxFollowers: plan.features.maxFollowers,
    historyDays: plan.features.historyDays,
    clinicSharing: plan.features.clinicSharing !== false,
    cloudBackup: plan.features.cloudBackup !== false,
    apple: plan.appleProductIds.join(', '),
    google: plan.googleProductIds.join(', '),
  });
  const [msg, setMsg] = useState(null);
  const [error, setError] = useState(null);
  const list = (s) => s.split(',').map((x) => x.trim()).filter(Boolean);

  async function save(e) {
    e.preventDefault();
    setError(null);
    setMsg(null);
    try {
      await api(`/portal/plans/${plan.id}`, {
        method: 'PUT',
        body: {
          name: f.name,
          features: { maxFollowers: Number(f.maxFollowers), historyDays: Number(f.historyDays), clinicSharing: f.clinicSharing, cloudBackup: f.cloudBackup },
          appleProductIds: list(f.apple),
          googleProductIds: list(f.google),
        },
      });
      setMsg(t('saved'));
      onSaved();
    } catch (err) {
      setError(err);
    }
  }
  const set = (k) => (e) => setF({ ...f, [k]: e.target.type === 'checkbox' ? e.target.checked : e.target.value });
  return (
    <Panel title={<>{plan.name} <span className="muted small" dir="ltr">{plan.id}</span></>}>
      <form className="stack" onSubmit={save}>
        <fieldset disabled={!editable} className="grid-3">
          <Field label={t('plan_name')}><input value={f.name} onChange={set('name')} /></Field>
          <Field label={t('max_followers')}><input type="number" min="0" max="100" value={f.maxFollowers} onChange={set('maxFollowers')} /></Field>
          <Field label={t('history_days')} hint={t('history_days_hint')}><input type="number" min="7" max="3650" value={f.historyDays} onChange={set('historyDays')} /></Field>
          <label className="check"><input type="checkbox" checked={f.cloudBackup} onChange={set('cloudBackup')} /> {t('feature_backup')}</label>
          <label className="check"><input type="checkbox" checked={f.clinicSharing} onChange={set('clinicSharing')} /> {t('feature_clinic')}</label>
          <span />
          {plan.id !== 'free' ? (
            <>
              <Field label={t('apple_products')} hint={t('products_hint')}><input value={f.apple} onChange={set('apple')} dir="ltr" /></Field>
              <Field label={t('google_products')} hint={t('products_hint')}><input value={f.google} onChange={set('google')} dir="ltr" /></Field>
            </>
          ) : null}
        </fieldset>
        <ErrorNote error={error} />
        {msg ? <Note tone="good">{msg}</Note> : null}
        {editable ? <div><button className="btn btn-primary">{t('save_plan')}</button></div> : <p className="muted small">{t('admin_only_edit')}</p>}
      </form>
    </Panel>
  );
}

export function Audit() {
  const { t, lang } = useI18n();
  const [page, setPage] = useState(0);
  const [action, setAction] = useState('');
  const { data, error } = useLoad(() => api(`/portal/audit${qs({ page, action })}`), [page, action]);
  return (
    <Page title={t('nav_audit')} subtitle={t('audit_intro')}>
      <div className="toolbar">
        <Segments label={t('action')} value={action} onChange={(v) => { setAction(v); setPage(0); }} options={[
          { value: '', label: t('all') }, { value: 'patient.', label: t('audit_patient') }, { value: 'user.', label: t('audit_user') },
          { value: 'sensor', label: t('audit_sensor') }, { value: 'subscription.', label: t('audit_subscription') }, { value: 'account.', label: t('audit_account') },
        ]} />
      </div>
      <ErrorNote error={error} />
      <Panel>
        {!data ? <Loading /> : data.entries.length ? (
          <div className="table-wrap">
            <table className="table">
              <thead><tr><th>{t('time')}</th><th>{t('who')}</th><th>{t('action')}</th><th>{t('target')}</th><th>IP</th></tr></thead>
              <tbody>
                {data.entries.map((a, i) => (
                  <tr key={i}>
                    <td>{dateTime(lang, a.at)}</td>
                    <td dir="ltr" className="cell-start">{a.actorEmail || '—'}{a.actorRole ? <span className="muted small"> {a.actorRole}</span> : null}</td>
                    <td><code>{a.action}</code></td>
                    <td dir="ltr" className="cell-start">{a.targetType === 'user' && a.targetId ? <Link to={`/users/${a.targetId}`}>{a.targetId.slice(0, 8)}</Link> : a.targetId || '—'}</td>
                    <td dir="ltr" className="cell-start muted small">{a.ip}</td>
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
