// Dates, numbers and glucose colours. Digits are always Western (0-9), as in the app.
//
// Browsers ship date data for English and Arabic but not for Sorani Kurdish (ckb), so every date and time is
// built here from the same month, weekday and AM/PM tables the app uses (app/lib/core/format.dart). Iraqi
// month names for Arabic.
const MONTHS = {
  en: ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'],
  ar: ['كانون الثاني', 'شباط', 'آذار', 'نيسان', 'أيار', 'حزيران', 'تموز', 'آب', 'أيلول', 'تشرين الأول', 'تشرين الثاني', 'كانون الأول'],
  ckb: ['کانوونی دووەم', 'شوبات', 'ئازار', 'نیسان', 'ئایار', 'حوزەیران', 'تەممووز', 'ئاب', 'ئەیلوول', 'تشرینی یەکەم', 'تشرینی دووەم', 'کانوونی یەکەم'],
};
// Index 0 = Sunday (Date.getDay()).
const DAYS = {
  en: ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'],
  ar: ['الأحد', 'الاثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة', 'السبت'],
  ckb: ['یەکشەممە', 'دووشەممە', 'سێشەممە', 'چوارشەممە', 'پێنجشەممە', 'هەینی', 'شەممە'],
};
const AMPM = { en: ['AM', 'PM'], ar: ['ص', 'م'], ckb: ['پ.ن', 'د.ن'] };
const SEP = { en: ', ', ar: '، ', ckb: '، ' };
const AGO = {
  en: { now: 'just now', min: (n) => `${n} min ago`, hour: (n) => `${n} h ago`, day: (n) => (n === 1 ? 'yesterday' : `${n} days ago`) },
  ar: { now: 'الآن', min: (n) => `قبل ${n} د`, hour: (n) => `قبل ${n} س`, day: (n) => (n === 1 ? 'أمس' : `قبل ${n} أيام`) },
  ckb: { now: 'ئێستا', min: (n) => `${n} خولەک لەمەوبەر`, hour: (n) => `${n} کاتژمێر لەمەوبەر`, day: (n) => (n === 1 ? 'دوێنێ' : `${n} ڕۆژ لەمەوبەر`) },
};

const L = (lang) => (lang in MONTHS ? lang : 'en');
const two = (n) => String(n).padStart(2, '0');
// Numbers and words keep their order in right-to-left text: the value is wrapped as one isolated run.
const iso = (s, lang) => (L(lang) === 'en' ? s : `\u2067${s}\u2069`);

function clock(lang, d) {
  const h12 = d.getHours() % 12 === 0 ? 12 : d.getHours() % 12;
  return `${h12}:${two(d.getMinutes())} ${AMPM[L(lang)][d.getHours() < 12 ? 0 : 1]}`;
}

/** "6 Nov 2026, 8:05 PM" */
export function dateTime(lang, v) {
  if (!v) return '—';
  const d = new Date(v);
  return iso(`${d.getDate()} ${MONTHS[L(lang)][d.getMonth()]} ${d.getFullYear()}${SEP[L(lang)]}${clock(lang, d)}`, lang);
}

/** "6 Nov 2026" */
export function date(lang, v) {
  if (!v) return '—';
  const d = new Date(v);
  return iso(`${d.getDate()} ${MONTHS[L(lang)][d.getMonth()]} ${d.getFullYear()}`, lang);
}

/** "Thu, 6 Nov" for a calendar day given as YYYY-MM-DD. */
export function dayLabel(lang, isoDate) {
  const d = new Date(`${isoDate}T00:00:00Z`);
  return iso(`${DAYS[L(lang)][d.getUTCDay()]}${SEP[L(lang)]}${d.getUTCDate()} ${MONTHS[L(lang)][d.getUTCMonth()]}`, lang);
}

/** "8:05 PM" */
export function time(lang, v) {
  return iso(clock(lang, new Date(v)), lang);
}

/** Chart axis: "6 AM", "12 PM". */
export function hourLabel(lang, h) {
  const hh = h % 24;
  const h12 = hh % 12 === 0 ? 12 : hh % 12;
  return iso(`${h12} ${AMPM[L(lang)][hh < 12 ? 0 : 1]}`, lang);
}

/** "5 min ago", "3 h ago", "2 days ago" in the language's own words. */
export function ago(lang, v) {
  if (!v) return '—';
  const w = AGO[L(lang)];
  const s = (Date.now() - new Date(v).getTime()) / 1000;
  if (s < 45) return w.now;
  if (s < 5400) return iso(w.min(Math.max(1, Math.round(s / 60))), lang);
  if (s < 129600) return iso(w.hour(Math.round(s / 3600)), lang);
  return iso(w.day(Math.round(s / 86400)), lang);
}

export function pct(v, digits = 0) {
  if (v === null || v === undefined || Number.isNaN(v)) return '—';
  if (v === 0) return '0%';
  if (v > 0 && v < 1 && digits === 0) return '<1%';
  return `${Number(v).toFixed(digits)}%`;
}

export const RANGE_ORDER = ['veryLow', 'low', 'inRange', 'high', 'veryHigh'];
export const RANGE_FILL = { veryLow: 'var(--vlow)', low: 'var(--low)', inRange: 'var(--in)', high: 'var(--high)', veryHigh: 'var(--vhigh)' };

export function glucoseClass(mgdl) {
  if (mgdl == null) return '';
  if (mgdl < 54) return 'g-vlow';
  if (mgdl < 70) return 'g-low';
  if (mgdl <= 180) return 'g-in';
  if (mgdl <= 250) return 'g-high';
  return 'g-vhigh';
}

export function trendArrow(trend) {
  return { 2: '↑', 1: '↗', 0: '→', '-1': '↘', '-2': '↓' }[trend] ?? '';
}
