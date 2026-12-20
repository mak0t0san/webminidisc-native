// verify_keystone.mjs — verify the native ksasm sidecar against the web
// ground truth (netmd-exploits' keystone ARM WASM build).
//
// Run from the webminidisc checkout so `netmd-exploits` resolves:
//   cd H:\GitHub\webminidisc
//   node H:\GitHub\webminidisc-native\tool\verify_keystone.mjs
//
// Requires: H:\GitHub\webminidisc-native\third_party\keystone\win\ksasm.exe
// (built by tool/fetch_binaries.ps1).
import { createRequire } from 'node:module';
import { spawnSync } from 'node:child_process';
import path from 'node:path';
import fs from 'node:fs';
import { fileURLToPath } from 'node:url';

// Resolve netmd-exploits from the CWD (the webminidisc checkout).
const require = createRequire(path.join(process.cwd(), 'cwd.cjs'));
const here = path.dirname(fileURLToPath(import.meta.url));
const ksasm = path.resolve(here, '..', 'third_party', 'keystone', 'win', 'ksasm.exe');

const ks = require('netmd-exploits/dist/assembler/keystone-arm.js');
const pkgDir = path.dirname(require.resolve('netmd-exploits/package.json'));

// Same init path as netmd-exploits' assembler.js (node: read the .wasm).
const wasm = new Promise((resolve, reject) =>
    fs.readFile(path.join(pkgDir, 'assembler.wasm'), (err, data) =>
        err ? reject(err) : resolve(data)));
await ks.construct(wasm);

console.log(`web    keystone API ${ks.API_MAJOR}.${ks.API_MINOR} (netmd-exploits WASM, ${pkgDir})`);
console.log(`native ksasm.exe: ${ksasm}`);

const snippets = [
    {
        name: 'ARM  push {r3,r4,lr} / bx lr',
        asm: 'push {r3,r4,lr}\nbx lr\n',
        mode: ks.MODE_ARM,
        flags: [],
    },
    {
        name: 'THUMB mov r0, #1 / bx lr',
        asm: 'mov r0, #1\nbx lr\n',
        mode: ks.MODE_THUMB,
        flags: ['--mode', '16'],
    },
    {
        name: 'ARM  literal pool .word 0x12345678',
        asm: 'nop\n.word 0x12345678\nbx lr\n',
        mode: ks.MODE_ARM,
        flags: [],
    },
];

const hex = (b) => [...b].map((x) => x.toString(16).padStart(2, '0')).join(' ');
let failures = 0;

for (const s of snippets) {
    const k = new ks.Keystone(ks.ARCH_ARM, s.mode);
    let web;
    try {
        web = Buffer.from(k.asm(s.asm, 0));
    } finally {
        try { k.close(); } catch { /* wrapper bug: bare ERR_OK in close() */ }
    }
    const r = spawnSync(ksasm, [...s.flags], { input: s.asm });
    const nat = Buffer.from(r.stdout ?? []);
    const ok = web.length > 0 && Buffer.compare(web, nat) === 0;
    if (!ok) failures++;
    console.log(`${ok ? 'PASS' : 'FAIL'}  ${s.name}`);
    console.log(`      web    [${web.length}] ${hex(web)}`);
    console.log(`      native [${nat.length}] ${hex(nat)} (exit ${r.status})`);
    if (!ok && r.stderr?.length) console.log(`      stderr: ${r.stderr.toString().trim()}`);
}

// Error path: bad instruction must exit non-zero with a message on stderr.
{
    const r = spawnSync(ksasm, [], { input: 'not-an-instruction\n' });
    const ok = r.status !== 0 && (r.stderr?.length ?? 0) > 0;
    if (!ok) failures++;
    console.log(`${ok ? 'PASS' : 'FAIL'}  error path (bad asm -> exit ${r.status})`);
    console.log(`      stderr: ${r.stderr?.toString().trim()}`);
}

console.log(failures === 0 ? '\nALL PASS' : `\n${failures} FAILURE(S)`);
process.exit(failures === 0 ? 0 : 1);
