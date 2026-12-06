// Glucose statistics for clinic reports. Same definitions as the app (app/lib/core/stats.dart).
const LOW = 70, HIGH = 180;

export function classify(v) {
  return v < 54 ? 'veryLow' : v < LOW ? 'low' : v <= HIGH ? 'inRange' : v <= 250 ? 'high' : 'veryHigh';
}

/** points: [{t: Date, mgdl}] (mgdl not null). expected: number of 3-minute slots in the period. */
export function glucoseStats(points, expected) {
  const n = points.length;
  if (!n) return null;
  let s = 0, s2 = 0, min = Infinity, max = -Infinity;
  const k = { veryLow: 0, low: 0, inRange: 0, high: 0, veryHigh: 0 };
  for (const p of points) {
    s += p.mgdl; s2 += p.mgdl * p.mgdl;
    if (p.mgdl < min) min = p.mgdl;
    if (p.mgdl > max) max = p.mgdl;
    k[classify(p.mgdl)]++;
  }
  const mean = s / n;
  const sd = Math.sqrt(Math.max(0, s2 / n - mean * mean));
  const pct = Object.fromEntries(Object.entries(k).map(([r, c]) => [r, (c / n) * 100]));
  return {
    count: n,
    mean: Math.round(mean),
    sd: Math.round(sd),
    cv: Math.round((sd / mean) * 1000) / 10,
    gmi: Math.round((3.31 + 0.02392 * mean) * 10) / 10,
    min, max,
    timeInRanges: pct,
    coverage: expected ? Math.min(100, Math.round((n / expected) * 100)) : null,
  };
}

/** Ambulatory glucose profile: 5/25/50/75/95th percentile per 15-minute slot, smoothed with neighbours. */
export function agp(points, tzOffsetMinutes = 0) {
  const buckets = Array.from({ length: 96 }, () => []);
  for (const p of points) {
    const local = new Date(p.t.getTime() + tzOffsetMinutes * 60_000);
    buckets[Math.floor((local.getUTCHours() * 60 + local.getUTCMinutes()) / 15)].push(p.mgdl);
  }
  const q = (a, f) => {
    const i = (a.length - 1) * f, lo = Math.floor(i), hi = Math.ceil(i);
    return a[lo] + (a[hi] - a[lo]) * (i - lo);
  };
  const raw = buckets.map((a) => {
    if (!a.length) return null;
    a.sort((x, y) => x - y);
    return [q(a, 0.05), q(a, 0.25), q(a, 0.5), q(a, 0.75), q(a, 0.95)];
  });
  return raw.map((r, i) => {
    const ns = [raw[(i + 95) % 96], r, raw[(i + 1) % 96]].filter(Boolean);
    if (!ns.length) return null;
    return [0, 1, 2, 3, 4].map((j) => Math.round(ns.reduce((s, x) => s + x[j], 0) / ns.length));
  });
}
