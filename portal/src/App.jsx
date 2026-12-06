import { BrowserRouter, Navigate, Route, Routes } from 'react-router-dom';

import { Loading } from './components/ui.jsx';
import { I18nProvider } from './lib/i18n.jsx';
import { isAdmin, isDoctor, isStaff, SessionProvider, useSession } from './lib/session.jsx';
import { Audit, Plans, Subscriptions } from './pages/Billing.jsx';
import { ClinicDetail, Clinics } from './pages/Clinics.jsx';
import { Layout } from './pages/Layout.jsx';
import { Overview } from './pages/Overview.jsx';
import { PatientReport } from './pages/PatientReport.jsx';
import { Patients } from './pages/Patients.jsx';
import { SensorDetail, Sensors } from './pages/Sensors.jsx';
import { ChangePassword, SignIn, TotpSetup } from './pages/SignIn.jsx';
import { UserDetail, Users } from './pages/Users.jsx';

function Gate() {
  const { state, me } = useSession();
  if (state === 'loading') return <Loading />;
  if (state === 'signedOut') return <SignIn />;
  if (state === 'totpSetup') return <TotpSetup />;
  if (state === 'changePassword') return <ChangePassword />;
  return (
    <Routes>
      <Route element={<Layout />}>
        {isStaff(me) ? (
          <>
            <Route index element={<Overview />} />
            <Route path="users" element={<Users />} />
            <Route path="users/:id" element={<UserDetail />} />
            <Route path="sensors" element={<Sensors />} />
            <Route path="sensors/:serial" element={<SensorDetail />} />
            <Route path="clinics" element={<Clinics />} />
            <Route path="clinics/:id" element={<ClinicDetail />} />
            <Route path="subscriptions" element={<Subscriptions />} />
            <Route path="plans" element={<Plans />} />
            {isAdmin(me) ? <Route path="audit" element={<Audit />} /> : null}
          </>
        ) : null}
        {isDoctor(me) ? (
          <>
            <Route index element={<Patients />} />
            <Route path="patients/:id" element={<PatientReport />} />
          </>
        ) : null}
        <Route path="*" element={<Navigate to="/" replace />} />
      </Route>
    </Routes>
  );
}

export function App() {
  return (
    <I18nProvider>
      <SessionProvider>
        <BrowserRouter basename="/portal">
          <Gate />
        </BrowserRouter>
      </SessionProvider>
    </I18nProvider>
  );
}
