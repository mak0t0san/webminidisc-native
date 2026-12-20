// Compare Tetris tetrisCode blobs: JS (netmd-exploits) vs Dart (_tetrisHex*).
// Run from the webminidisc checkout:
//   cd H:\GitHub\webminidisc
//   node H:\GitHub\webminidisc-native\tool\check_tetris.mjs
import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';
import { createHash } from 'node:crypto';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
const require = createRequire(path.join(process.cwd(), 'cwd.cjs'));
const cm = require('netmd-exploits/dist/assembler/core-macros');
const tet = require('netmd-exploits/dist/exploits/tetris');

const esm = { device: { hwid: 9, versionCode: 'S1.600', isHimd: false },
  iface: null, factoryIface: null, armAssembler: null, thumbAssembler: null, log: () => {} };
const t = new tet.Tetris(esm);
const store = t.getPropertyStore();
const jsHex = store.tetrisCode;

const here = path.dirname(fileURLToPath(import.meta.url));
const dartSrc = readFileSync(path.resolve(here, '..', 'lib', 'exploits', 'exploits.dart'), 'utf8');
const h = (s) => createHash('sha256').update(s).digest('hex').slice(0, 12);

for (const vc of Object.keys(jsHex)) {
  // JS store value is a byte array; Dart uses a hex string. Normalize to hex.
  const arr = Array.from(jsHex[vc]);
  const js = arr.map((b) => b.toString(16).padStart(2, '0')).join('');
  const suffix = vc.slice(1).replace('.', '');
  const m = dartSrc.match(new RegExp(`const _tetrisHex${suffix} =\\s*'([0-9a-fA-F]+)'`, 's'));
  const dart = m ? m[1].replace(/\s+/g, '').toLowerCase() : null;
  console.log(vc, 'js', arr.length, h(js), '| dart', dart ? dart.length / 2 + ' ' + h(dart) : 'MISSING',
    '|', dart === js ? 'MATCH' : 'DIFF');
}