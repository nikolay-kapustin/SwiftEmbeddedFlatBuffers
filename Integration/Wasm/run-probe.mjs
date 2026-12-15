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
for (const required of ['memory:memory', 'function:fb_probe', 'function:fb_probe_large_struct', 'function:fb_probe_telemetry']) {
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
console.log('PASS');
