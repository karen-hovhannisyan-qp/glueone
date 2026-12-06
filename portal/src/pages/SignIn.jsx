// Sign-in, first-time authenticator setup and the forced password change for new accounts.
import QRCode from 'qrcode';
import { useEffect, useState } from 'react';

import { ErrorNote, Field } from '../components/ui.jsx';
import { api } from '../lib/api.js';
import { useI18n } from '../lib/i18n.jsx';
import { useSession } from '../lib/session.jsx';
import { LanguageSelect } from './Layout.jsx';

function Frame({ title, intro, children }) {
  const { t } = useI18n();
  return (
    <main className="auth">
      <div className="auth-card">
        <div className="auth-top">
          <p className="wordmark" dir="ltr">Glu-One</p>
          <LanguageSelect />
        </div>
        <p className="muted small">{t('portal_name')}</p>
        <h1>{title}</h1>
        {intro ? <p className="muted">{intro}</p> : null}
        {children}
      </div>
    </main>
  );
}

export function SignIn() {
  const { t } = useI18n();
  const { refresh } = useSession();
  const [form, setForm] = useState({ email: '', password: '', code: '' });
  const [needCode, setNeedCode] = useState(false);
  const [error, setError] = useState(null);
  const [busy, setBusy] = useState(false);

  async function submit(e) {
    e.preventDefault();
    setBusy(true);
    setError(null);
    try {
      await api('/portal/login', { method: 'POST', body: { email: form.email, password: form.password, code: needCode ? form.code : undefined } });
      await refresh();
    } catch (err) {
      if (err.code === 'totp_required') setNeedCode(true);
      else setError(err);
    } finally {
      setBusy(false);
    }
  }

  const set = (k) => (e) => setForm({ ...form, [k]: e.target.value });
  return (
    <Frame title={t('sign_in')} intro={t('sign_in_intro')}>
      <form onSubmit={submit} className="stack">
        <Field label={t('email')}><input type="email" autoComplete="username" required value={form.email} onChange={set('email')} dir="ltr" /></Field>
        <Field label={t('password')}><input type="password" autoComplete="current-password" required value={form.password} onChange={set('password')} dir="ltr" /></Field>
        {needCode ? (
          <Field label={t('auth_code')} hint={t('auth_code_hint')}>
            <input inputMode="numeric" autoComplete="one-time-code" pattern="[0-9 ]{6,7}" required autoFocus value={form.code} onChange={set('code')} dir="ltr" />
          </Field>
        ) : null}
        <ErrorNote error={error} />
        <button className="btn btn-primary" disabled={busy}>{needCode ? t('verify') : t('sign_in')}</button>
      </form>
    </Frame>
  );
}

export function TotpSetup() {
  const { t } = useI18n();
  const { refresh, logout } = useSession();
  const [setup, setSetup] = useState(null);
  const [qr, setQr] = useState('');
  const [code, setCode] = useState('');
  const [error, setError] = useState(null);

  useEffect(() => {
    api('/portal/totp/setup')
      .then(async (s) => {
        setSetup(s);
        setQr(await QRCode.toDataURL(s.uri, { margin: 1, width: 200, color: { dark: '#0F1C3F', light: '#FFFFFF' } }));
      })
      .catch(setError);
  }, []);

  async function submit(e) {
    e.preventDefault();
    setError(null);
    try {
      await api('/portal/totp/enable', { method: 'POST', body: { code } });
      await refresh();
    } catch (err) {
      setError(err);
    }
  }

  return (
    <Frame title={t('totp_title')} intro={t('totp_intro')}>
      {qr ? <img className="qr" src={qr} alt={t('totp_qr_alt')} width="200" height="200" /> : null}
      {setup ? <p className="small muted">{t('totp_manual')} <code dir="ltr">{setup.secret.replace(/(.{4})/g, '$1 ').trim()}</code></p> : null}
      <form onSubmit={submit} className="stack">
        <Field label={t('auth_code')}><input inputMode="numeric" autoComplete="one-time-code" required value={code} onChange={(e) => setCode(e.target.value)} dir="ltr" /></Field>
        <ErrorNote error={error} />
        <button className="btn btn-primary">{t('totp_turn_on')}</button>
        <button type="button" className="btn btn-quiet" onClick={logout}>{t('sign_out')}</button>
      </form>
    </Frame>
  );
}

export function ChangePassword() {
  const { t } = useI18n();
  const { refresh } = useSession();
  const [form, setForm] = useState({ current: '', password: '', confirm: '' });
  const [error, setError] = useState(null);

  async function submit(e) {
    e.preventDefault();
    if (form.password !== form.confirm) return setError({ code: 'passwords_differ' });
    setError(null);
    try {
      await api('/auth/password/change', { method: 'POST', body: { current: form.current, password: form.password } });
      await refresh();
    } catch (err) {
      setError(err);
    }
  }
  const set = (k) => (e) => setForm({ ...form, [k]: e.target.value });
  return (
    <Frame title={t('new_password_title')} intro={t('new_password_intro')}>
      <form onSubmit={submit} className="stack">
        <Field label={t('temporary_password')}><input type="password" autoComplete="current-password" required value={form.current} onChange={set('current')} dir="ltr" /></Field>
        <Field label={t('new_password')} hint={t('password_rule')}><input type="password" autoComplete="new-password" minLength={8} required value={form.password} onChange={set('password')} dir="ltr" /></Field>
        <Field label={t('confirm_password')}><input type="password" autoComplete="new-password" required value={form.confirm} onChange={set('confirm')} dir="ltr" /></Field>
        <ErrorNote error={error} />
        <button className="btn btn-primary">{t('save_password')}</button>
      </form>
    </Frame>
  );
}
