// Runs the stage-1 Wasm probe in Node.js: no imports are allowed, the
// module must export its memory and `fb_probe`, and fb_probe(41) must be 42.
import { readFile } from 'node:fs/promises';

const path = process.argv[2];
const module = await WebAssembly.compile(await readFile(path));
const imports = WebAssembly.Module.imports(module);
const exports = WebAssembly.Module.exports(module).map((e) => `${e.kind}:${e.name}`);
console.log(`imports: ${JSON.stringify(imports)}`);
console.log(`exports: ${JSON.stringify(exports)}`);
if (imports.length !== 0) {
  console.error('FAIL: unexpected imports');
  process.exit(1);
}
for (const required of ['memory:memory', 'function:fb_probe', 'function:fb_probe_large_struct', 'function:fb_probe_telemetry',
  'function:fb_corpus_case', 'function:fb_corpus_value']) {
  if (!exports.includes(required)) {
    console.error(`FAIL: missing export ${required}`);
    process.exit(1);
  }
}
const instance = await WebAssembly.instantiate(module, {});
const result = instance.exports.fb_probe(41) >>> 0;
console.log(`fb_probe(41) = ${result}`);
if (result !== 42) {
  console.error(`FAIL: expected 42, got 0x${result.toString(16)}`);
  process.exit(1);
}
const large = instance.exports.fb_probe_large_struct(41) >>> 0;
console.log(`fb_probe_large_struct(41) = ${large}`);
if (large !== 42) {
  console.error(`FAIL: expected 42, got 0x${large.toString(16)}`);
  process.exit(1);
}
const telemetry = instance.exports.fb_probe_telemetry(41) >>> 0;
console.log(`fb_probe_telemetry(41) = ${telemetry}`);
if (telemetry !== 42) {
  console.error(`FAIL: expected 42, got 0x${telemetry.toString(16)}`);
  process.exit(1);
}
// The corrupted-message corpus: 3 fixtures × 4 kinds of damage.
for (let base = 0; base < 3; base++) {
  for (let kind = 0; kind < 4; kind++) {
    const ok = instance.exports.fb_corpus_case(base, kind) === 1;
    const [mutants, accepted, violations, digest, expected] =
      [0, 1, 2, 3, 4].map((i) => instance.exports.fb_corpus_value(i) >>> 0);
    const hex = (v) => `0x${v.toString(16).padStart(8, '0')}`;
    console.log(`corpus ${base}/${kind}: ${mutants} mutants, accepted ${accepted}, violations ${violations}, ` +
      `digest ${hex(digest)} ${ok ? 'ok' : `MISMATCH, host ${hex(expected)}`}`);
    if (!ok) process.exit(1);
  }
}
console.log('PASS');
