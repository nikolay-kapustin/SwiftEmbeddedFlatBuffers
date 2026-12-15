// The exchange through the memory of the real Wasm module (§4.6, §6.2):
//   node dist/src/wasm.js exchange.wasm FIXTURES-DIR
import * as assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { build, check, messages, type Message } from './telemetry.js';

const [path, fixtures] = process.argv.slice(2);
const module = new WebAssembly.Module(readFileSync(path));
assert.deepEqual(WebAssembly.Module.imports(module), [], 'the module must have no imports');
const { exports } = new WebAssembly.Instance(module);
const memory = exports.memory as WebAssembly.Memory;

/** Calls an export; every value crosses as i32 and is read as unsigned. */
function call(name: string, ...values: number[]): number {
  return (exports[name] as (...v: number[]) => number)(...values) >>> 0;
}

/** FlatBufferError raw values. */
const status = { ok: 0, outOfBounds: 1, invalidFileIdentifier: 6, bufferTooSmall: 15, indexOutOfRange: 13 };
const capacity = call('fb_capacity');

/** A fresh view of the result; never kept across a call that may grow memory. */
function result(): Uint8Array {
  const pointer = call('fb_result_ptr');
  const length = call('fb_result_len');
  assert.ok(pointer <= memory.buffer.byteLength && length <= memory.buffer.byteLength - pointer);
  return new Uint8Array(memory.buffer, pointer, length);
}

function write(data: Uint8Array): void {
  assert.ok(data.length <= capacity, 'the frame fits the published range');
  new Uint8Array(memory.buffer, call('fb_buffer_ptr'), capacity).set(data);
}

let checks = 0;
function passed(text: string): void {
  checks += 1;
  console.log(`wasm exchange: ${text}`);
}

assert.equal(call('fb_buffer_ptr') % 8, 0);

// Wasm -> JS, without an intermediate file.
const encoded = new Map<Message, Uint8Array>();
messages.forEach((message, which) => {
  assert.equal(call('fb_encode', which, capacity), status.ok);
  const view = result();
  assert.equal(view.byteOffset % 8, 0, 'frame alignment');
  check(message, view, 'swift');
  encoded.set(message, view.slice());
  passed(`${message}: ${view.length} bytes encoded in Wasm, every value read in JS`);
});

// JS, flatc and Swift frames -> Wasm: verified, then compared by value.
messages.forEach((message, which) => {
  const frames: [string, Uint8Array][] = [
    ['JS builder', build(message)],
    ['flatc', readFileSync(`${fixtures}/${message}.bin`)],
    ['Swift', encoded.get(message)!],
  ];
  for (const [source, frame] of frames) {
    write(frame);
    assert.equal(call('fb_verify', frame.length), status.ok, `${source} ${message}: fb_verify`);
    assert.equal(call('fb_check', which, frame.length), 0, `${source} ${message}: fb_check`);
    // The comparison does compare: the other message must not pass.
    assert.ok(call('fb_check', 1 - which, frame.length) >= 100, 'fb_check of the wrong message');
    passed(`${message} from ${source}: ${frame.length} bytes verified and compared in Wasm`);
  }
});

// Refusals: no result is published, and the module stays usable.
const full = encoded.get('telemetry')!;
for (const [name, which, limit, want] of [
  ['one byte short', 0, full.length - 1, status.bufferTooSmall],
  ['no space', 0, 0, status.bufferTooSmall],
  ['limit above the capacity', 0, capacity + 1, status.outOfBounds],
  ['limit of -1', 0, -1, status.outOfBounds],
  ['unknown message', 9, capacity, status.indexOutOfRange],
] as const) {
  assert.equal(call('fb_encode', 0, capacity), status.ok);
  assert.notEqual(call('fb_result_len'), 0);
  assert.equal(call('fb_encode', which, limit), want, name);
  assert.equal(call('fb_result_len'), 0, `${name}: result length`);
}
assert.equal(call('fb_encode', 0, full.length), status.ok, 'exact capacity');
assert.deepEqual(result().slice(), full);
passed('refused encodings publish nothing; the exact capacity works afterwards');

for (const length of [capacity + 1, -1, 0x80000000]) {
  assert.equal(call('fb_verify', length), status.outOfBounds, `fb_verify(${length})`);
  assert.equal(call('fb_check', 0, length), status.outOfBounds, `fb_check(${length})`);
}
const damaged = full.slice();
damaged[4] ^= 1;
write(damaged);
assert.equal(call('fb_verify', damaged.length), status.invalidFileIdentifier);
write(full);
for (const length of [0, 1, 7, full.length / 2]) {
  assert.notEqual(call('fb_verify', length), status.ok, `cut to ${length}`);
}
assert.equal(call('fb_verify', full.length), status.ok);
passed('lengths above the capacity, a damaged frame and cut frames are refused');

// Reuse: the same bytes every time, whatever the range held before.
for (let round = 0; round < 100; round += 1) {
  new Uint8Array(memory.buffer, call('fb_buffer_ptr'), capacity).fill(round);
  const which = round % 2;
  assert.equal(call('fb_encode', which, capacity), status.ok);
  assert.deepEqual(result().slice(), encoded.get(messages[which]), `round ${round}`);
}
passed('100 encodings into a reused range are byte-identical');

// Growth detaches old views; the result itself stays where it was.
assert.equal(call('fb_encode', 0, capacity), status.ok);
const old = result();
memory.grow(1);
assert.equal(old.length, 0, 'the old view is detached');
check('telemetry', result(), 'swift');
passed('after memory growth the old view is empty and a new one reads the result');

console.log(`wasm exchange: ${checks} groups passed`);
