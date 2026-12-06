import { createContext, useCallback, useContext, useEffect, useState } from 'react';

import { api } from './api.js';

const Session = createContext(null);

/** state: 'loading' | 'signedOut' | 'totpSetup' | 'changePassword' | 'ready' */
export function SessionProvider({ children }) {
  const [state, setState] = useState('loading');
  const [me, setMe] = useState(null);

  const refresh = useCallback(async () => {
    try {
      const r = await api('/portal/me');
      setMe(r);
      setState(r.user.mustChangePassword ? 'changePassword' : 'ready');
    } catch (e) {
      if (e.code === 'totp_setup_required') setState('totpSetup');
      else {
        setMe(null);
        setState('signedOut');
      }
    }
  }, []);

  useEffect(() => {
    refresh();
  }, [refresh]);

  const logout = useCallback(async () => {
    try {
      await api('/portal/logout', { method: 'POST', body: {} });
    } finally {
      setMe(null);
      setState('signedOut');
    }
  }, []);

  return <Session.Provider value={{ state, me, refresh, logout, setState }}>{children}</Session.Provider>;
}

export function useSession() {
  return useContext(Session);
}

export const isStaff = (me) => me && (me.user.role === 'support' || me.user.role === 'admin');
export const isAdmin = (me) => me?.user.role === 'admin';
export const isDoctor = (me) => me?.user.role === 'clinician';
