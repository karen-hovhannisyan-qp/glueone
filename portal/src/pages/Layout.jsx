import { NavLink, Outlet } from 'react-router-dom';

import { Icon } from '../components/ui.jsx';
import { useI18n } from '../lib/i18n.jsx';
import { isAdmin, isDoctor, isStaff, useSession } from '../lib/session.jsx';

export function LanguageSelect() {
  const { lang, setLang, t } = useI18n();
  return (
    <label className="lang">
      <span className="sr-only">{t('language')}</span>
      <select value={lang} onChange={(e) => setLang(e.target.value)}>
        <option value="en">English</option>
        <option value="ar">العربية</option>
        <option value="ckb">کوردی</option>
      </select>
    </label>
  );
}

export function Layout() {
  const { t } = useI18n();
  const { me, logout } = useSession();
  const nav = [];
  if (isStaff(me)) {
    nav.push(['/', 'overview', t('nav_overview')], ['/users', 'users', t('nav_users')], ['/sensors', 'sensors', t('nav_sensors')],
      ['/clinics', 'clinics', t('nav_clinics')], ['/subscriptions', 'subscriptions', t('nav_subscriptions')], ['/plans', 'plans', t('nav_plans')]);
    if (isAdmin(me)) nav.push(['/audit', 'audit', t('nav_audit')]);
  }
  if (isDoctor(me)) nav.push(['/', 'patients', t('nav_patients')]);

  return (
    <div className="shell">
      <aside className="side">
        <div className="brand">
          <span className="wordmark" dir="ltr">Glu-One</span>
          <span className="muted small">{isDoctor(me) ? t('portal_for_clinics') : t('portal_for_team')}</span>
        </div>
        <nav aria-label={t('portal_name')}>
          {nav.map(([to, icon, label]) => (
            <NavLink key={to} to={to} end={to === '/'} className={({ isActive }) => (isActive ? 'nav on' : 'nav')}>
              <Icon name={icon} />
              <span>{label}</span>
            </NavLink>
          ))}
        </nav>
        <div className="side-foot">
          <p className="who">
            <span>{me.user.name || me.user.email}</span>
            <span className="muted small">{t(`role_${me.user.role}`)}</span>
            {me.clinics?.length ? <span className="muted small">{me.clinics.map((c) => c.name).join(', ')}</span> : null}
          </p>
          <LanguageSelect />
          <button className="nav nav-button" onClick={logout}><Icon name="logout" /><span>{t('sign_out')}</span></button>
        </div>
      </aside>
      <main className="main" id="main">
        <Outlet />
      </main>
    </div>
  );
}
