import { Link } from 'react-router-dom';

import { ErrorNote, Loading, Note, Page, Panel, useLoad } from '../components/ui.jsx';
import { api } from '../lib/api.js';
import { useI18n } from '../lib/i18n.jsx';

export function Overview() {
  const { t } = useI18n();
  const { data, error } = useLoad(() => api('/portal/stats'), []);
  if (error) return <Page title={t('nav_overview')}><ErrorNote error={error} /></Page>;
  if (!data) return <Page title={t('nav_overview')}><Loading /></Page>;

  const figures = [
    [data.users, t('stat_users'), t('stat_users_new', { n: data.newUsers7d })],
    [data.activeSensors, t('stat_active_sensors'), t('stat_paired_today', { n: data.pairedToday })],
    [data.uploading24h, t('stat_uploading'), null],
    [data.activeSubscriptions, t('stat_subscriptions'), null],
    [data.inStock, t('stat_in_stock'), null],
    [data.clinics, t('stat_clinics'), null],
  ];
  return (
    <Page title={t('nav_overview')} subtitle={t('overview_intro')}>
      <Panel>
        <dl className="figures">
          {figures.map(([n, label, sub]) => (
            <div key={label}>
              <dt>{label}</dt>
              <dd>{n}</dd>
              {sub ? <dd className="muted small">{sub}</dd> : null}
            </div>
          ))}
        </dl>
      </Panel>
      <Panel title={t('needs_attention')}>
        {data.ssnPending === 0 && data.ssnFailures7d === 0 ? (
          <p className="muted">{t('nothing_needs_attention')}</p>
        ) : (
          <ul className="plain-list">
            {data.ssnPending > 0 ? <li><Note tone="warn">{t('attn_ssn_pending', { n: data.ssnPending })} <Link to="/sensors?status=paired">{t('open_sensors')}</Link></Note></li> : null}
            {data.ssnFailures7d > 0 ? <li><Note tone="danger">{t('attn_ssn_failures', { n: data.ssnFailures7d })}</Note></li> : null}
          </ul>
        )}
      </Panel>
    </Page>
  );
}
