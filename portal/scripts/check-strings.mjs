// Every key used in the portal exists in all three languages, with the same {placeholders}.
import { readdirSync, readFileSync, statSync } from 'node:fs';
import { join } from 'node:path';
import { STRINGS } from '../src/lib/strings.js';

const files = [];
(function walk(d) { for (const f of readdirSync(d)) { const p = join(d, f); statSync(p).isDirectory() ? walk(p) : /\.jsx?$/.test(f) && files.push(p); } })('src');
const used = new Set();
for (const f of files) for (const m of readFileSync(f, 'utf8').matchAll(/\bt\('([a-z0-9_]+)'/g)) used.add(m[1]);
let bad = 0;
const en = STRINGS.en;
for (const k of used) if (!(k in en)) { console.log('missing in en:', k); bad++; }
for (const lang of ['ar', 'ckb']) {
  for (const k of Object.keys(en)) {
    if (!(k in STRINGS[lang])) { console.log(`missing in ${lang}:`, k); bad++; continue; }
    const a = [...en[k].matchAll(/\{(\w+)\}/g)].map((m) => m[1]).sort().join();
    const b = [...STRINGS[lang][k].matchAll(/\{(\w+)\}/g)].map((m) => m[1]).sort().join();
    if (a !== b) { console.log(`placeholders differ in ${lang}:`, k); bad++; }
  }
  for (const k of Object.keys(STRINGS[lang])) if (!(k in en)) { console.log(`extra in ${lang}:`, k); bad++; }
}
console.log(`${used.size} keys used, ${Object.keys(en).length} defined, ${bad} problems`);
process.exit(bad ? 1 : 0);
