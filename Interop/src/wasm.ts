// The exchange of all 15 official fixtures through the memory of the real
// Wasm module (§4.6, §6.2):
//   node dist/src/wasm.js exchange.wasm FIXTURES-DIR
import * as assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { cases } from './cases.js';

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
const status = {
  ok: 0, outOfBounds: 1, invalidSizePrefix: 5, invalidFileIdentifier: 6, indexOutOfRange: 13, bufferTooSmall: 15,
};
const capacity = call('fb_capacity');
const names = Object.keys(cases);
assert.equal(names.length, 15);

/** Messages one schema can read; another version of it counts as the same. */
const families = [
  ['telemetry', 'telemetry_minimal'], ['sample'], ['sample_prefixed'], ['fields_values', 'fields_empty'],
  ['item_v1', 'item_v2'], ['collections'], ['collections_prefixed'], ['envelope_v1', 'envelope_v2'],
  ['union_vector_empty', 'union_vector_mixed', 'union_vector_absent'],
];
const family = (name: string) => families.findIndex((members) => members.includes(name));
const prefixed = (name: string) => name.endsWith('_prefixed');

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

/** A failed call publishes nothing, whatever was there before. */
function refused(text: string, want: number | 'any', name: string, ...values: number[]): void {
  assert.equal(call('fb_encode', 0, capacity), status.ok);
  assert.notEqual(call('fb_result_len'), 0);
  const got = call(name, ...values);
  if (want === 'any') assert.notEqual(got, status.ok, text);
  else assert.equal(got, want, text);
  assert.equal(call('fb_result_len'), 0, `${text}: result length`);
}

let groups = 0;
function passed(text: string): void {
  groups += 1;
  console.log(`wasm exchange: ${text}`);
}

assert.equal(call('fb_buffer_ptr') % 16, 0);

// Wasm -> JS, without an intermediate file.
const encoded = new Map<string, Uint8Array>();
names.forEach((name, which) => {
  assert.equal(call('fb_encode', which, capacity), status.ok, `${name}: fb_encode`);
  const view = result();
  // Collections holds a struct with force_align: 16.
  assert.equal(view.byteOffset % (name.startsWith('collections') ? 16 : 4), 0, `${name}: frame alignment`);
  cases[name].check(view, 'swift');
  encoded.set(name, view.slice());
  passed(`${name}: ${view.length} bytes encoded in Wasm, every value read in JS`);
});

// JS, flatc and Swift frames -> Wasm: verified, then compared by value. Then
// the same frame under every other message number.
let wrong = 0;
names.forEach((name, which) => {
  const frames: [string, Uint8Array][] = [
    ['JS', cases[name].build()],
    ['flatc', readFileSync(`${fixtures}/${name}.bin`)],
    ['Swift', encoded.get(name)!],
  ];
  for (const [source, frame] of frames) {
    const text = `${source} ${name}`;
    write(frame);
    assert.equal(call('fb_verify', which, frame.length), status.ok, `${text}: fb_verify`);
    assert.equal(call('fb_check', which, frame.length), 0, `${text}: fb_check`);
    names.forEach((other, number) => {
      if (number === which) return;
      const got = call('fb_verify', number, frame.length);
      if (family(other) === family(name)) {
        // The same schema or a compatible version: valid, but another message.
        assert.equal(got, status.ok, `${text} as ${other}: fb_verify`);
        assert.ok(call('fb_check', number, frame.length) >= 100, `${text} as ${other}: fb_check`);
      } else {
        // The root offset of a small plain frame may pass for a size prefix
        // (fields_empty): such a frame is refused later, by another check.
        if (!prefixed(name) && !prefixed(other)) {
          assert.equal(got, status.invalidFileIdentifier, `${text} as ${other}: fb_verify`);
        } else if (!prefixed(name) && new DataView(frame.buffer, frame.byteOffset).getUint32(0, true) !== frame.length - 4) {
          assert.equal(got, status.invalidSizePrefix, `${text} as ${other}: fb_verify`);
        } else {
          assert.notEqual(got, status.ok, `${text} as ${other}: fb_verify`);
        }
        assert.notEqual(call('fb_check', number, frame.length), 0, `${text} as ${other}: fb_check`);
      }
      wrong += 1;
    });
    for (const length of [0, 1, 7, frame.length >> 1]) {
      assert.notEqual(call('fb_verify', which, length), status.ok, `${text} cut to ${length}`);
    }
  }
  passed(`${name}: ${frames.map(([source, frame]) => `${source} ${frame.length}`).join(', ')} bytes verified and compared in Wasm`);
});
passed(`${wrong} readings with another message number refused, or valid but unequal for the same schema`);

// Refusals: no result is published, and the module stays usable.
names.forEach((name, which) => {
  const full = encoded.get(name)!;
  refused(`${name}: one byte short`, status.bufferTooSmall, 'fb_encode', which, full.length - 1);
  refused(`${name}: no space`, status.bufferTooSmall, 'fb_encode', which, 0);
  for (const limit of [capacity + 1, -1]) {
    refused(`${name}: limit ${limit}`, status.outOfBounds, 'fb_encode', which, limit);
  }
  assert.equal(call('fb_encode', which, full.length), status.ok, `${name}: exact capacity`);
  assert.deepEqual(result().slice(), full, `${name}: exact capacity`);
  for (const length of [capacity + 1, -1, 0x80000000]) {
    refused(`${name}: fb_verify(${length})`, status.outOfBounds, 'fb_verify', which, length);
    refused(`${name}: fb_check(${length})`, status.outOfBounds, 'fb_check', which, length);
  }
  const damaged = full.slice();
  damaged[prefixed(name) ? 8 : 4] ^= 1;
  write(damaged);
  assert.equal(call('fb_verify', which, full.length), status.invalidFileIdentifier, `${name}: damaged identifier`);
  assert.equal(call('fb_result_len'), 0);
});
for (const number of [names.length, 0x80000000, -1]) {
  refused(`message ${number}`, status.indexOutOfRange, 'fb_encode', number, capacity);
  refused(`message ${number}`, status.indexOutOfRange, 'fb_verify', number, 64);
  refused(`message ${number}`, status.indexOutOfRange, 'fb_check', number, 64);
}
passed('refused calls publish nothing for any message; the exact capacity works afterwards');

// Reuse: the same bytes every time, whatever the range held before.
for (let round = 0; round < 300; round += 1) {
  new Uint8Array(memory.buffer, call('fb_buffer_ptr'), capacity).fill(round & 0xff);
  const which = round % names.length;
  assert.equal(call('fb_encode', which, capacity), status.ok);
  assert.deepEqual(result().slice(), encoded.get(names[which]), `round ${round}`);
}
passed('300 encodings into a reused range are byte-identical');

// Growth detaches old views; the result itself stays where it was.
assert.equal(call('fb_encode', 0, capacity), status.ok);
const old = result();
memory.grow(1);
assert.equal(old.length, 0, 'the old view is detached');
cases[names[0]].check(result(), 'swift');
passed('after memory growth the old view is empty and a new one reads the result');

console.log(`wasm exchange: ${groups} groups passed`);
