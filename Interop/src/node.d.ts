// The few Node.js and WebAssembly APIs used here, so that tsc needs neither
// @types/node nor the DOM library.
declare module 'node:fs' {
  export function readFileSync(path: string): Uint8Array;
  export function writeFileSync(path: string, data: Uint8Array): void;
}
declare module 'node:assert/strict' {
  export function equal(actual: unknown, expected: unknown, message?: string): void;
  export function notEqual(actual: unknown, expected: unknown, message?: string): void;
  export function deepEqual(actual: unknown, expected: unknown, message?: string): void;
  export function ok(value: unknown, message?: string): asserts value;
}
declare const process: { argv: string[] };
declare const console: { log(...values: unknown[]): void };
declare class TextEncoder { encode(text: string): Uint8Array; }
declare namespace WebAssembly {
  class Module { constructor(bytes: Uint8Array); static imports(m: Module): object[]; }
  class Instance { constructor(m: Module); readonly exports: Record<string, unknown>; }
  interface Memory { readonly buffer: ArrayBuffer; grow(pages: number): number; }
}
