// The demo glucose model (same as the app's demo sensor): a daily rhythm, dawn rise, meals, walks after some
// dinners, an occasional night-time low and sensor noise. Used by the demo seed and the App Review demo feed.
const MIN = 60_000;

function rnd(seed) { const x = Math.sin(seed * 12.9898) * 43758.5453; return x - Math.floor(x); }
export function mealsFor(day) {
  const y = day.getFullYear(), mo = day.getMonth(), d = day.getDate(), seed = d + (mo + 1) * 31, r = (k) => rnd(seed * 7 + k);
  return [
    [new Date(y, mo, d, 7, 30 + Math.round(r(1) * 50)).getTime(), 0, 0.3 + r(2) * 0.55],
    [new Date(y, mo, d, 13, 20 + Math.round(r(3) * 60)).getTime(), 1, 0.9 + r(4) * 0.6],
    [new Date(y, mo, d, 20, 30 + Math.round(r(5) * 60)).getTime(), 2, 0.7 + r(6) * 0.6],
  ];
}
export function walked(day) { return rnd(day.getDate() * 13 + day.getMonth() + 1) > 0.5; }
export function glucoseAt(ms, p) {
  const t = new Date(ms), h = t.getHours() + t.getMinutes() / 60;
  let g = p.base + 7 * Math.sin((2 * Math.PI * (h - 9)) / 24) + 20 * Math.exp(-((h - 6.5) ** 2) / 1.6);
  for (const off of [0, -1]) {
    const day = new Date(t.getFullYear(), t.getMonth(), t.getDate() + off);
    for (const [mt, type, amp] of mealsFor(day)) {
      const x = Math.trunc((ms - mt) / MIN);
      if (x <= 0 || x > 300) continue;
      let a = 78 * amp * p.meal;
      if (type === 2 && walked(day)) a *= 0.45;
      g += a * (x / 48) * Math.exp(1 - x / 48);
    }
  }
  if ((t.getDate() + p.lowDay) % 5 === 3 && h > 2 && h < 4.5) g -= 46 * Math.sin((Math.PI * (h - 2)) / 2.5);
  const m = ms / MIN;
  g += 4 * Math.sin(m / 17) + 3 * Math.sin(m / 41 + t.getDate()) + 2 * Math.sin(m / 7.3);
  return Math.min(400, Math.max(40, Math.round(g)));
}

/** Trend id as the SDK reports it: 2 rise fast, 1 rise, 0 steady, -1 fall, -2 fall fast. */
export function trendAt(ms, p) {
  const slope = (glucoseAt(ms, p) - glucoseAt(ms - 15 * MIN, p)) / 15; // mg/dL per minute
  if (slope >= 2) return 2;
  if (slope >= 1) return 1;
  if (slope <= -2) return -2;
  if (slope <= -1) return -1;
  return 0;
}
