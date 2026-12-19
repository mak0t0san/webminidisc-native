// Extract quoted format strings (hex/% token soup) from TS and Dart files,
// compare as sorted multisets with whitespace normalized.
import { readFileSync } from 'node:fs';

const fmtRe = /'((?:[0-9a-fA-F]{2,4}|%\??[<>*#bwdsqxzB%]| )+)'/g;

function extract(path) {
  const src = readFileSync(path, 'utf8');
  const out = [];
  for (const m of src.matchAll(fmtRe)) {
    const s = m[1];
    if (!s.includes(' ') && !s.includes('%')) continue; // bare hex words
    out.push(s.replace(/\s+/g, ' ').trim());
  }
  return out.sort();
}

const pairs = [
  [
    'H:/GitHub/webminidisc/node_modules/netmd-js/dist/netmd-interface.js',
    'H:/GitHub/webminidisc-native/lib/netmd/netmd_interface.dart',
  ],
  [
    'H:/GitHub/webminidisc/node_modules/netmd-js/dist/netmd.js',
    'H:/GitHub/webminidisc-native/lib/netmd/transport.dart',
  ],
  [
    'H:/GitHub/webminidisc/src/services/interfaces/netmd.ts',
    'H:/GitHub/webminidisc-native/lib/netmd/flows.dart',
  ],
];

for (const [ts, dart] of pairs) {
  const a = extract(ts);
  const b = extract(dart);
  const cnt = (arr) => {
    const m = new Map();
    for (const s of arr) m.set(s, (m.get(s) ?? 0) + 1);
    return m;
  };
  const ma = cnt(a);
  const mb = cnt(b);
  console.log(`\n=== ${ts.split('/').pop()} (${a.length}) vs ${dart.split('/').pop()} (${b.length})`);
  for (const [s, n] of ma) {
    const dn = mb.get(s) ?? 0;
    if (n !== dn) console.log(`TS x${n} vs DART x${dn}: ${s}`);
  }
  for (const [s, n] of mb) {
    if (!ma.has(s)) console.log(`DART-only x${n}: ${s}`);
  }
}