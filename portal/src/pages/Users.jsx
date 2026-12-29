import { useState } from 'react';
import { Link, useLocation, useNavigate, useParams } from 'react-router-dom';

import { Badge, Empty, ErrorNote, Field, Icon, Loading, Note, Page, Panel, Segments, useLoad } from '../components/ui.jsx';
import { api, qs } from '../lib/api.js';
import { ago, date, dateTime } from '../lib/format.js';
import { useI18n } from '../lib/i18n.jsx';
import { isAdmin, useSession } from '../lib/session.jsx';

export function Users() {
  const { t, lang } = useI18n();
  const nav = useNavigate();
  const location = useLocation();
  const [q, setQ] = useState('');
  const [role, setRole] = useState('');
  const [page, setPage] = useState(0);
  const { data, error, loading } = useLoad(() => api(`/portal/users${qs({ q, role, page })}`), [q, role, page]);

  return (
    <Page title={t('nav_users')} subtitle={t('users_intro')}>
      {location.state?.notice ? <Note tone="good">{location.state.notice}</Note> : null}
      <div className="toolbar">
        <input type="search" placeholder={t('search_users')} aria-label={t('search_users')} value={q} onChange={(e) => { setQ(e.target.value); setPage(0); }} />
        <Segments label={t('role')} value={role} onChange={(v) => { setRole(v); setPage(0); }} options={[
          { value: '', label: t('all') }, { value: 'user', label: t('role_user') }, { value: 'clinician', label: t('role_clinician') },
          { value: 'support', label: t('role_support') }, { value: 'admin', label: t('role_admin') },
        ]} />
      </div>
      <ErrorNote error={error} />
      <Panel>
        {loading && !data ? <Loading /> : data?.users.length ? (
          <div className="table-wrap">
            <table className="table">
              <thead><tr><th>{t('name')}</th><th>{t('email')}</th><th>{t('role')}</th><th>{t('active_sensor')}</th><th>{t('last_upload')}</th><th>{t('joined')}</th></tr></thead>
              <tbody>
                {data.users.map((u) => (
                  <tr key={u.id} className="clickable" onClick={() => nav(`/users/${u.id}`)}>
                    <td><Link to={`/users/${u.id}`}>{u.name || '—'}</Link>{u.disabled ? <> <Badge tone="danger">{t('disabled')}</Badge></> : null}</td>
                    <td dir="ltr" className="cell-start">{u.email}</td>
                    <td>{t(`role_${u.role}`)}</td>
                    <td className="tabular">{u.activeSensor || '—'}</td>
                    <td>{u.lastUpload ? ago(lang, u.lastUpload) : '—'}</td>
                    <td>{date(lang, u.createdAt)}</td>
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

export function Pager({ page, setPage, hasMore }) {
  const { t } = useI18n();
  if (page === 0 && !hasMore) return null;
  return (
    <div className="pager">
      <button className="btn btn-quiet" disabled={page === 0} onClick={() => setPage(page - 1)}>{t('previous')}</button>
      <span className="muted small">{t('page_n', { n: page + 1 })}</span>
      <button className="btn btn-quiet" disabled={!hasMore} onClick={() => setPage(page + 1)}>{t('next')}</button>
    </div>
  );
}

const SENSOR_TONE = { in_stock: 'neutral', assigned: 'info', paired: 'good', ended: 'neutral', blocked: 'danger' };
export const sensorTone = (s) => SENSOR_TONE[s] || 'neutral';

export function UserDetail() {
  const { id } = useParams();
  const { t, lang } = useI18n();
  const { me } = useSession();
  const { data, error, reload } = useLoad(() => api(`/portal/users/${id}`), [id]);
  const [msg, setMsg] = useState(null);
  const [actionError, setActionError] = useState(null);
  const [grant, setGrant] = useState({ planId: 'plus', days: 30 });
  const [confirmEmail, setConfirmEmail] = useState('');
  const navigate = useNavigate();

  async function act(fn, done) {
    setActionError(null);
    setMsg(null);
    try {
      await fn();
      setMsg(done);
      await reload();
    } catch (e) {
      setActionError(e);
    }
  }

  if (error) return <Page title={t('nav_users')}><ErrorNote error={error} /></Page>;
  if (!data) return <Page title={t('nav_users')}><Loading /></Page>;
  const u = data.user;
  return (
    <Page
      title={u.name || u.email}
      subtitle={<span dir="ltr">{u.email}</span>}
      actions={<Link className="btn btn-quiet" to="/users"><Icon name="back" size={16} />{t('all_users')}</Link>}
    >
      {msg ? <Note tone="good">{msg}</Note> : null}
      <ErrorNote error={actionError} />
      <div className="grid-2">
        <Panel title={t('account')}>
          <dl className="kv">
            <dt>{t('role')}</dt><dd>{t(`role_${u.role}`)}</dd>
            <dt>{t('language')}</dt><dd>{{ en: 'English', ar: 'العربية', ckb: 'کوردی' }[u.language]}</dd>
            <dt>{t('diabetes_type')}</dt><dd>{u.diabetesType ? t(`dt_${u.diabetesType}`) : '—'}</dd>
            <dt>{t('joined')}</dt><dd>{dateTime(lang, u.createdAt)}</dd>
            <dt>{t('last_sign_in')}</dt><dd>{dateTime(lang, u.lastLoginAt)}</dd>
            <dt>{t('consent')}</dt><dd>
              {u.consentVersion ? `${u.consentVersion}, ${date(lang, u.consentAt)}` : '—'}
              {u.healthConsentWithdrawnAt ? <span className="warn-text block">{t('consent_withdrawn_on', { d: date(lang, u.healthConsentWithdrawnAt) })}</span> : null}
            </dd>
            <dt>{t('last_upload')}</dt><dd>{data.sync.lastUpload ? ago(lang, data.sync.lastUpload) : '—'}<span className="muted small"> {t('readings_7d', { n: data.sync.readings7d })}</span></dd>
            <dt>{t('status')}</dt><dd>{u.disabled ? <Badge tone="danger">{t('disabled')}</Badge> : <Badge tone="good">{t('active')}</Badge>}</dd>
          </dl>
          <div className="row-actions">
            <button className="btn btn-quiet" onClick={() => act(() => api(`/portal/users/${id}/password-reset`, { method: 'POST', body: {} }), t('reset_sent'))}>{t('send_password_reset')}</button>
            {u.id !== me.user.id ? (
              <button className="btn btn-quiet btn-danger" onClick={() => act(() => api(`/portal/users/${id}`, { method: 'PATCH', body: { disabled: !u.disabled } }), u.disabled ? t('enabled_done') : t('disabled_done'))}>
                {u.disabled ? t('enable_account') : t('disable_account')}
              </button>
            ) : null}
            {isAdmin(me) && u.id !== me.user.id ? (
              <select aria-label={t('change_role')} value={u.role} onChange={(e) => act(() => api(`/portal/users/${id}`, { method: 'PATCH', body: { role: e.target.value } }), t('role_changed'))}>
                {['user', 'clinician', 'support', 'admin'].map((r) => <option key={r} value={r}>{t(`role_${r}`)}</option>)}
              </select>
            ) : null}
          </div>
        </Panel>

        <Panel title={t('plan')}>
          <p><strong>{data.entitlement.plan.name}</strong></p>
          {data.entitlement.subscription ? (
            <p className="muted">{t(`platform_${data.entitlement.subscription.platform}`)}, {t('until', { d: date(lang, data.entitlement.subscription.expiresAt) })}</p>
          ) : <p className="muted">{t('no_subscription')}</p>}
          <form className="inline-form" onSubmit={(e) => { e.preventDefault(); act(() => api(`/portal/users/${id}/grant`, { method: 'POST', body: { planId: grant.planId, days: Number(grant.days) } }), t('granted')); }}>
            <Field label={t('grant_plan')}>
              <select value={grant.planId} onChange={(e) => setGrant({ ...grant, planId: e.target.value })}><option value="plus">Glu-One Plus</option></select>
            </Field>
            <Field label={t('days')}><input type="number" min="1" max="3660" value={grant.days} onChange={(e) => setGrant({ ...grant, days: e.target.value })} /></Field>
            <button className="btn btn-quiet">{t('grant')}</button>
          </form>
          <p className="muted small">{t('grant_hint')}</p>
        </Panel>
      </div>

      <Panel title={t('nav_sensors')}>
        {data.sensors.length ? (
          <div className="table-wrap">
            <table className="table">
              <thead><tr><th>{t('serial')}</th><th>{t('status')}</th><th>{t('paired')}</th><th>{t('ends')}</th><th>{t('verification')}</th></tr></thead>
              <tbody>
                {data.sensors.map((s) => (
                  <tr key={s.serial}>
                    <td className="tabular"><Link to={`/sensors/${s.serial}`}>{s.serial}</Link></td>
                    <td><Badge tone={sensorTone(s.status)}>{t(`sensor_${s.status}`)}</Badge></td>
                    <td>{dateTime(lang, s.pairedAt)}</td>
                    <td>{s.endedAt ? `${dateTime(lang, s.endedAt)} (${t(`end_${s.endReason}`, {}) })` : dateTime(lang, s.expiresAt)}</td>
                    <td>{s.ssnStatus ? t(`ssn_${s.ssnStatus}`) : '—'}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        ) : <Empty>{t('no_sensors_yet')}</Empty>}
      </Panel>

      <div className="grid-2">
        <Panel title={t('sharing')}>
          {data.shares.length ? (
            <ul className="plain-list">
              {data.shares.map((s) => <li key={s.id}>{s.kind === 'clinic' ? t('shares_with_clinic', { c: s.clinicName }) : t('followed_by', { e: s.followerEmail })}</li>)}
            </ul>
          ) : <p className="muted">{t('not_sharing')}</p>}
        </Panel>
        <Panel title={t('devices')}>
          {data.devices.length ? (
            <ul className="plain-list">
              {data.devices.map((d, i) => <li key={i}>{d.platform === 'ios' ? 'iPhone' : 'Android'} <span className="muted small" dir="ltr">{d.appVersion || ''}</span> <span className="muted small">{ago(lang, d.lastSeenAt)}</span></li>)}
            </ul>
          ) : <p className="muted">{t('no_devices')}</p>}
        </Panel>
      </div>

      {isAdmin(me) && u.id !== me.user.id && (u.role === 'user' || u.role === 'clinician') ? (
        <Panel title={t('delete_account')}>
          <p className="muted">{t('delete_account_body')}</p>
          <form
            className="inline-form"
            onSubmit={async (e) => {
              e.preventDefault();
              setActionError(null);
              try {
                await api(`/portal/users/${id}`, { method: 'DELETE', body: { confirmEmail } });
                navigate('/users', { state: { notice: t('account_deleted', { e: u.email }) } });
              } catch (err) {
                setActionError(err);
              }
            }}
          >
            <Field label={t('delete_account_confirm', { e: u.email })}>
              <input type="email" dir="ltr" autoComplete="off" value={confirmEmail} onChange={(e) => setConfirmEmail(e.target.value)} />
            </Field>
            <button className="btn btn-quiet btn-danger" disabled={confirmEmail.trim().toLowerCase() !== u.email.toLowerCase()}>{t('delete_account_action')}</button>
          </form>
        </Panel>
      ) : null}
    </Page>
  );
}
