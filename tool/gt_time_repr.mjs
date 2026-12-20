// Ground-truth extraction of the AtracRecovery time-representation helpers
// (module-internal in atrac-recovery-interface.js): eval the function block
// and print test vectors as JSON for the Dart port test.
import fs from 'node:fs';

const src = fs.readFileSync(
    'H:/GitHub/webminidisc/node_modules/netmd-exploits/dist/exploits/atrac-recovery/atrac-recovery-interface.js',
    'utf8');
// Functions live between the first comment and `const defaultReturn`.
const start = src.indexOf('function timeToRepresentation');
const end = src.indexOf('const defaultReturn');
const block = src.slice(start, end);
const mod = new Function(`${block};
return { timeToRepresentation, representationToTime,
  translateRepresentationToLP4, translateRepresentationToLP2Mono,
  translateRepresentationFromLP4, translateRepresentationFromLP2Mono,
  validSector };`)();

const secondsList = [0, 1, 59, 60, 100, 3599, 3600, 7543, 12345];
const vectors = [];
for (const s of secondsList) {
    const r = mod.timeToRepresentation(s);
    vectors.push({ seconds: s, rep: { low: r.low, high: r.high, type: r.type },
        back: mod.representationToTime(r) });
    for (const fn of ['translateRepresentationToLP4', 'translateRepresentationToLP2Mono',
            'translateRepresentationFromLP4', 'translateRepresentationFromLP2Mono']) {
        const r2 = mod.timeToRepresentation(s);
        mod[fn](r2);
        vectors.push({ seconds: s, fn,
            rep: { low: r2.low, high: r2.high, type: r2.type } });
    }
}
// validSector on synthetic frames.
const good = new Uint8Array(212 * 2);
for (let f = 0; f < 2; f++) {
    good[f * 212] = 0x42; good[f * 212 + 211] = 0x42;
    good[f * 212 + 1] = 0x11; good[f * 212 + 210] = 0x11;
}
const bad = Uint8Array.from(good);
bad[212] = 0x43;
console.log(JSON.stringify({ vectors,
    validGood: mod.validSector(good), validBad: mod.validSector(bad) }, null, 1));
