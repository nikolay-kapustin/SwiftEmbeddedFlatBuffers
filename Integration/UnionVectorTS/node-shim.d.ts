// The few Node.js APIs exchange.ts uses, so that tsc needs no @types/node.
declare module 'node:fs' {
  export function readFileSync(path: string): Uint8Array;
  export function writeFileSync(path: string, data: Uint8Array): void;
}
declare const process: { argv: string[] };
