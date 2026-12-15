// Helpers shared by the messages of the exchange.
import * as assert from 'node:assert/strict';

/** Who wrote a binary. */
export type Writer = 'swift' | 'official';

/** A float field, or 'default' when the writer left it out as equal to 0. */
export type Float = number | 'default';

export function float(present: boolean, value: number): Float {
  if (present) return value;
  assert.ok(Object.is(value, 0), 'an absent float reads as +0');
  return 'default';
}

/**
 * The expected reading of a source value −0.0. A written value is compared by
 * bits whoever wrote it. flatc and JS may leave it out; Swift always writes it.
 */
export const negativeZero = (seen: Float, writer: Writer): Float =>
  writer === 'official' && seen === 'default' ? 'default' : -0;

/** One message: the official encoder and the comparison of every value. */
export interface MessageCase {
  build(): Uint8Array;
  check(data: Uint8Array, writer: Writer): void;
}

export const I64_MIN = -(2n ** 63n);
export const U64_MAX = 2n ** 64n - 1n;

export const utf8 = (text: string): number[] => Array.from(new TextEncoder().encode(text));

/** The bytes of a string read with Encoding.UTF8_BYTES; null when absent. */
export const bytes = (value: string | Uint8Array | null): number[] | null =>
  value === null ? null : Array.from(value as Uint8Array);

/**
 * A vector as an array, null when the field is absent. The official reader does
 * not check lengths: a broken one must fail here, not exhaust the memory.
 */
export function list<T>(present: boolean, length: number, at: (i: number) => T): T[] | null {
  assert.ok(length <= 1024, `vector length ${length}`);
  return present ? Array.from({ length }, (_, i) => at(i)) : null;
}

/**
 * Compares `read(data)` with `want`. Strict deepEqual uses Object.is, so −0
 * and 0 differ. Repeated on a subrange of a larger array with a non-zero
 * byteOffset; both starts are 16-byte aligned, as typed-array accessors need.
 */
export function compare<T>(label: string, data: Uint8Array, read: (data: Uint8Array) => T, want: T): void {
  assert.deepEqual(read(new Uint8Array(data)), want, label);
  const larger = new Uint8Array(data.length + 48).fill(0xee);
  larger.set(data, 16);
  const part = larger.subarray(16, 16 + data.length);
  assert.equal(part.byteOffset, 16);
  assert.deepEqual(read(part), want, `${label}, subrange`);
}
