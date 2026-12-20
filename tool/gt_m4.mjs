// M4 exploit GT vectors: assembled bytes + store values for the netmd-exploits
// ports (ForceTOCEdit / EnterServiceMode / Tetris / MonoSPUpload / SPUpload).
// Run from the webminidisc checkout so `netmd-exploits` resolves:
//   cd H:\GitHub\webminidisc
//   node H:\GitHub\webminidisc-native\tool\gt_m4.mjs > gt_m4_out.json
import { createRequire } from 'node:module';
import path from 'node:path';
const require = createRequire(path.join(process.cwd(), 'cwd.cjs'));

const ne = require('netmd-exploits');
const cm = require('netmd-exploits/dist/assembler/core-macros');
const { Wireformat, MDTrack } = require('netmd-js');

const arm = await ne.Assembler.create(cm.CORE_MACROS, 'ARM');
const thumb = await ne.Assembler.create(cm.CORE_MACROS, 'THUMB');
const mk = (vc) => ({
  device: { hwid: 9, versionCode: vc, isHimd: false },
  iface: null,
  factoryIface: null,
  armAssembler: arm,
  thumbAssembler: thumb,
  log: () => {},
});

const hex = (u8) => Buffer.from(u8.buffer ?? u8, u8.byteOffset ?? 0, u8.length ?? u8.byteLength).toString('hex');
const out = {};
for (const vc of ['S1.600', 'S1.000']) {
  const esm = mk(vc);
  const force = new ne.ForceTOCEdit(esm);
  out[`force.trigger.${vc}`] = hex(force.assembleProperty('triggerCode'));
  out[`force.raise2.${vc}`] = hex(force.assembleProperty('raiseLowerCode', { lowerOrRaise: 0x02 }));
  const enter = new ne.EnterServiceMode(esm);
  out[`enter.main.${vc}`] = hex(enter.assembleProperty('mainCode'));
  const tet = new ne.Tetris(esm);
  out[`tetris.bootstrap.${vc}`] = hex(tet.assembleProperty('bootstrap'));
  out[`tetris.code.len.${vc}`] = tet.getProperty('tetrisCode').length;
  const mono = new ne.MonoSPUpload(esm);
  out[`mono.addr.${vc}`] = mono.getProperty('address');
  out[`mono.val.${vc}`] = hex(mono.getProperty('value'));
}

// SPUpload.prepareTrack: version-independent rewrap of a synthetic 2-sector
// track (+100 trailing bytes to exercise the partial-sector path).
{
  const esm = mk('S1.600');
  const sp = new ne.SPUpload(esm);
  const data = Uint8Array.from({ length: 2332 * 2 + 100 }, (_, i) => i & 0xff);
  const t = new MDTrack('x', Wireformat.l105kbps, data, 0x400, undefined, undefined);
  const rt = sp.prepareTrack(t);
  out['sp.prepTrack.len'] = rt.data.byteLength;
  out['sp.prepTrack.hex'] = hex(rt.data);
  out['sp.prepTrack.frames'] = rt.getFrameCount();
}
console.log(JSON.stringify(out, null, 1));