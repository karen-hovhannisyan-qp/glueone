import { useState } from 'react';
import { Link, useParams } from 'react-router-dom';

import { Badge, Empty, ErrorNote, Field, Icon, Loading, Note, Page, Panel, useLoad } from '../components/ui.jsx';
import { api } from '../lib/api.js';
import { ago, date } from '../lib/format.js';
import { useI18n } from '../lib/i18n.jsx';

export function Clinics() {
  const { t, lang } = useI18n();
  const { data, error, reload } = useLoad(() => api('/portal/clinics'), []);
  const [form, setForm] = useState({ name: '', city: '', phone: '' });
  const [formError, setFormError] = useState(null);

  async function create(e) {
    e.preventDefault();
    setFormError(null);
    try {
      await api('/portal/clinics', { method: 'POST', body: { name: form.name, city: form.city || undefined, phone: form.phone || undefined } });
      setForm({ name: '', city: '', phone: '' });
      reload();
    } catch (err) {
      setFormError(err);
    }
  }
  const set = (k) => (e) => setForm({ ...form, [k]: e.target.value });
  return (
    <Page title={t('nav_clinics')} subtitle={t('clinics_intro')}>
      <ErrorNote error={error} />
      <Panel>
        {!data ? <Loading /> : data.clinics.length ? (
          <div className="table-wrap">
            <table className="table">
              <thead><tr><th>{t('clinic')}</th><th>{t('city')}</th><th className="num">{t('doctors')}</th><th className="num">{t('patients')}</th><th>{t('added')}</th></tr></thead>
              <tbody>
                {data.clinics.map((c) => (
                  <tr key={c.id}><td><Link to={`/clinics/${c.id}`}>{c.name}</Link></td><td>{c.city || '—'}</td><td className="num">{c.members}</td><td className="num">{c.patients}</td><td>{date(lang, c.createdAt)}</td></tr>
                ))}
              </tbody>
            </table>
          </div>
        ) : <Empty>{t('no_clinics')}</Empty>}
      </Panel>
      <Panel title={t('add_clinic')}>
        <form className="inline-form" onSubmit={create}>
          <Field label={t('clinic_name')}><input required minLength={2} value={form.name} onChange={set('name')} /></Field>
          <Field label={t('city')}><input value={form.city} onChange={set('city')} /></Field>
          <Field label={t('phone')}><input value={form.phone} onChange={set('phone')} dir="ltr" /></Field>
          <button className="btn btn-primary">{t('add_clinic')}</button>
        </form>
        <ErrorNote error={formError} />
      </Panel>
    </Page>
  );
}

export function ClinicDetail() {
  const { id } = useParams();
  const { t, lang, rtl } = useI18n();
  const { data, error, reload } = useLoad(() => api(`/portal/clinics/${id}`), [id]);
  const [form, setForm] = useState({ email: '', name: '', isAdmin: false, language: 'ar' });
  const [created, setCreated] = useState(null);
  const [formError, setFormError] = useState(null);

  async function add(e) {
    e.preventDefault();
    setFormError(null);
    setCreated(null);
    try {
      const r = await api(`/portal/clinics/${id}/members`, { method: 'POST', body: form });
      setCreated(r);
      setForm({ email: '', name: '', isAdmin: false, language: form.language });
      reload();
    } catch (err) {
      setFormError(err);
    }
  }
  async function remove(userId) {
    await api(`/portal/clinics/${id}/members/${userId}`, { method: 'DELETE' });
    reload();
  }

  if (error) return <Page title={t('clinic')}><ErrorNote error={error} /></Page>;
  if (!data) return <Page title={t('clinic')}><Loading /></Page>;
  const c = data.clinic;
  return (
    <Page title={c.name} subtitle={[c.city, t('n_patients', { n: c.patients })].filter(Boolean).join(rtl ? '، ' : ', ')} actions={<Link className="btn btn-quiet" to="/clinics"><Icon name="back" size={16} />{t('all_clinics')}</Link>}>
      <Panel title={t('doctors')}>
        {data.members.length ? (
          <table className="table">
            <thead><tr><th>{t('name')}</th><th>{t('email')}</th><th>{t('two_step')}</th><th>{t('last_sign_in')}</th><th /></tr></thead>
            <tbody>
              {data.members.map((m) => (
                <tr key={m.id}>
                  <td>{m.name || '—'}{m.isAdmin ? <> <Badge tone="info">{t('clinic_admin')}</Badge></> : null}</td>
                  <td dir="ltr" className="cell-start">{m.email}</td>
                  <td>{m.totpEnabled ? <Badge tone="good">{t('on')}</Badge> : <Badge tone="warn">{t('not_set_up')}</Badge>}</td>
                  <td>{m.lastLoginAt ? ago(lang, m.lastLoginAt) : t('never')}</td>
                  <td className="cell-end"><button className="btn btn-quiet btn-small" onClick={() => remove(m.id)}>{t('remove')}</button></td>
                </tr>
              ))}
            </tbody>
          </table>
        ) : <Empty>{t('no_doctors')}</Empty>}
      </Panel>
      <Panel title={t('add_doctor')}>
        <p className="muted">{t('add_doctor_help')}</p>
        <form className="inline-form" onSubmit={add}>
          <Field label={t('email')}><input type="email" required value={form.email} onChange={(e) => setForm({ ...form, email: e.target.value })} dir="ltr" /></Field>
          <Field label={t('name')}><input value={form.name} onChange={(e) => setForm({ ...form, name: e.target.value })} /></Field>
          <Field label={t('language')}>
            <select value={form.language} onChange={(e) => setForm({ ...form, language: e.target.value })}><option value="en">English</option><option value="ar">العربية</option><option value="ckb">کوردی</option></select>
          </Field>
          <label className="check"><input type="checkbox" checked={form.isAdmin} onChange={(e) => setForm({ ...form, isAdmin: e.target.checked })} /> {t('clinic_admin')}</label>
          <button className="btn btn-primary">{t('add_doctor')}</button>
        </form>
        <ErrorNote error={formError} />
        {created ? (
          <Note tone="good">
            {created.temporaryPassword ? <>{t('doctor_created', { e: created.member.email })} <code dir="ltr">{created.temporaryPassword}</code></> : t('doctor_added', { e: created.member.email })}
          </Note>
        ) : null}
      </Panel>
    </Page>
  );
}
