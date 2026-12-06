// Glucose charts drawn as SVG. Time always runs left to right, also in Arabic and Kurdish (as in the app).
import { useI18n } from '../lib/i18n.jsx';
import { hourLabel, pct, RANGE_FILL, RANGE_ORDER, time } from '../lib/format.js';

export function TirBar({ ranges, height = 12, label }) {
  if (!ranges) return <div className="tir tir-empty" style={{ height }} />;
  return (
    <div className="tir" style={{ height }} role="img" aria-label={label} dir="ltr">
      {RANGE_ORDER.filter((k) => ranges[k] > 0).map((k) => (
        <span key={k} style={{ flexGrow: Math.max(0.3, ranges[k]), background: RANGE_FILL[k] }} />
      ))}
    </div>
  );
}

export function TirLegend({ ranges }) {
  const { t } = useI18n();
  const rows = [
    ['veryHigh', t('range_vhigh'), '> 250'],
    ['high', t('range_high'), '181–250'],
    ['inRange', t('range_in'), '70–180'],
    ['low', t('range_low'), '54–69'],
    ['veryLow', t('range_vlow'), '< 54'],
  ];
  return (
    <table className="tir-legend">
      <tbody>
        {rows.map(([k, name, range]) => (
          <tr key={k}>
            <td><span className="swatch" style={{ background: RANGE_FILL[k] }} /></td>
            <td>{name}<span className="muted small" dir="ltr"> {range} mg/dL</span></td>
            <td className="num"><span dir="ltr">{pct(ranges?.[k])}</span></td>
          </tr>
        ))}
      </tbody>
    </table>
  );
}

const W = 720, H = 260, PAD_L = 8, PAD_R = 44, PAD_T = 10, PAD_B = 26;

function yScale(lo, hi) {
  return (v) => PAD_T + ((hi - v) / (hi - lo)) * (H - PAD_T - PAD_B);
}

function Axis({ lo, hi, ticks }) {
  const { lang } = useI18n();
  const y = yScale(lo, hi);
  const x1 = W - PAD_R;
  return (
    <g>
      <rect x={PAD_L} y={y(180)} width={x1 - PAD_L} height={y(70) - y(180)} fill="var(--band)" />
      <path d={`M${PAD_L} ${y(180)}H${x1}M${PAD_L} ${y(70)}H${x1}`} stroke="var(--band-edge)" />
      {[70, 180, 250].filter((v) => v < hi).map((v) => (
        <text key={v} x={x1 + 6} y={y(v) + 4} className="axis-label" fill={v === 250 ? 'var(--muted)' : 'var(--in-text)'}>{v}</text>
      ))}
      {ticks.map((tk, i) => (
        <g key={tk.x}>
          <path d={`M${tk.x} ${H - PAD_B}v4`} stroke="var(--line)" />
          {/* Edge labels are anchored inwards so they aren't cut off at the sides of the chart. */}
          <text x={tk.x} y={H - 8} textAnchor={i === 0 ? 'start' : i === ticks.length - 1 ? 'end' : 'middle'} className="axis-label" fill="var(--muted)">{tk.h !== undefined ? hourLabel(lang, tk.h) : tk.label}</text>
        </g>
      ))}
    </g>
  );
}

/** Ambulatory glucose profile: 96 slots of [p5, p25, p50, p75, p95]. */
export function AgpChart({ agp }) {
  const { t } = useI18n();
  const slots = agp || [];
  let hi = 250;
  for (const s of slots) if (s) hi = Math.max(hi, s[4] + 10);
  hi = Math.min(hi, 400);
  const lo = 40;
  const y = yScale(lo, hi);
  const x = (i) => PAD_L + ((i + 0.5) / 96) * (W - PAD_R - PAD_L);
  const pts = slots.map((s, i) => (s ? [i, s] : null)).filter(Boolean);
  const band = (top, bot) =>
    pts.length ? `M${pts.map(([i, s]) => `${x(i).toFixed(1)} ${y(s[top]).toFixed(1)}`).join('L')}L${pts.slice().reverse().map(([i, s]) => `${x(i).toFixed(1)} ${y(s[bot]).toFixed(1)}`).join('L')}Z` : '';
  const median = pts.length ? `M${pts.map(([i, s]) => `${x(i).toFixed(1)} ${y(s[2]).toFixed(1)}`).join('L')}` : '';
  const ticks = [0, 6, 12, 18, 24].map((h) => ({ x: PAD_L + (h / 24) * (W - PAD_R - PAD_L), h }));
  return (
    <svg viewBox={`0 0 ${W} ${H}`} className="chart" role="img" aria-label={t('agp_title')} dir="ltr">
      <Axis lo={lo} hi={hi} ticks={ticks} />
      <path d={band(4, 0)} fill="var(--agp-outer)" />
      <path d={band(3, 1)} fill="var(--agp-inner)" />
      <path d={median} fill="none" stroke="var(--brand)" strokeWidth="2.2" strokeLinejoin="round" />
    </svg>
  );
}

/** One day's readings with meal markers. */
export function DayTrace({ readings, journal, from, to }) {
  const { t, lang } = useI18n();
  let hi = 250;
  for (const r of readings) hi = Math.max(hi, r.mgdl + 15);
  hi = Math.min(hi, 400);
  const lo = 40;
  const y = yScale(lo, hi);
  const x = (ms) => PAD_L + ((ms - from) / (to - from)) * (W - PAD_R - PAD_L);
  const colour = (v) => (v < 54 ? 'var(--vlow)' : v < 70 ? 'var(--low)' : v <= 180 ? 'var(--in)' : v <= 250 ? 'var(--high-line)' : 'var(--vhigh)');
  const segs = [];
  for (let i = 1; i < readings.length; i++) {
    const a = readings[i - 1], b = readings[i];
    if (b.t - a.t > 10 * 60_000) continue;
    segs.push(<path key={i} d={`M${x(a.t).toFixed(1)} ${y(a.mgdl).toFixed(1)}L${x(b.t).toFixed(1)} ${y(b.mgdl).toFixed(1)}`} stroke={colour((a.mgdl + b.mgdl) / 2)} strokeWidth="2" strokeLinecap="round" />);
  }
  const ticks = [];
  for (let h = 0; h <= 24; h += 3) ticks.push({ x: x(from + h * 3_600_000), h: new Date(from + h * 3_600_000).getHours() });
  return (
    <svg viewBox={`0 0 ${W} ${H}`} className="chart" role="img" aria-label={t('day_trace')} dir="ltr">
      <Axis lo={lo} hi={hi} ticks={ticks} />
      {segs}
      {journal.filter((j) => j.t >= from && j.t <= to).map((j, i) => (
        <g key={i}>
          <path d={`M${x(j.t)} ${PAD_T}V${H - PAD_B}`} stroke="var(--marker)" strokeDasharray="2 3" />
          <circle cx={x(j.t)} cy={H - PAD_B} r="4.5" fill={j.kind === 'meal' ? 'var(--brand)' : 'var(--in)'} stroke="var(--surface)" strokeWidth="1.5">
            <title>{`${time(lang, j.t)} ${j.title || ''}`}</title>
          </circle>
        </g>
      ))}
    </svg>
  );
}
