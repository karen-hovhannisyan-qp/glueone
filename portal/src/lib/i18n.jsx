import { createContext, useCallback, useContext, useEffect, useMemo, useState } from 'react';

import { STRINGS } from './strings.js';

const I18n = createContext(null);

function initialLang() {
  try {
    const saved = localStorage.getItem('glu.lang');
    if (saved && STRINGS[saved]) return saved;
  } catch {
    /* storage unavailable */
  }
  const nav = (navigator.language || 'en').toLowerCase();
  if (nav.startsWith('ckb') || nav.startsWith('ku')) return 'ckb';
  if (nav.startsWith('ar')) return 'ar';
  return 'en';
}

export function I18nProvider({ children }) {
  const [lang, setLangState] = useState(initialLang);

  useEffect(() => {
    document.documentElement.lang = lang;
    document.documentElement.dir = lang === 'en' ? 'ltr' : 'rtl';
  }, [lang]);

  const setLang = useCallback((l) => {
    setLangState(l);
    try {
      localStorage.setItem('glu.lang', l);
    } catch {
      /* storage unavailable */
    }
  }, []);

  const t = useCallback((key, args) => {
    const s = STRINGS[lang]?.[key] ?? STRINGS.en[key] ?? key;
    return args ? s.replace(/\{(\w+)\}/g, (m, k) => (args[k] !== undefined ? String(args[k]) : m)) : s;
  }, [lang]);

  const value = useMemo(() => ({ lang, setLang, t, rtl: lang !== 'en' }), [lang, setLang, t]);
  return <I18n.Provider value={value}>{children}</I18n.Provider>;
}

export function useI18n() {
  return useContext(I18n);
}

/** Server error codes → readable text. */
export function errorText(t, err) {
  if (!err) return '';
  const key = `err_${err.code}`;
  const s = t(key);
  return s === key ? err.detail || err.message || t('err_generic') : s;
}
