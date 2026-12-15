// All 15 official fixtures by name, in the order of `Fixture` in
// Integration/Fixtures/FixtureSchemas.swift: the index is the message number
// of the Wasm exchange.
import type { MessageCase } from './common.js';
import { fixtureCases } from './fixtures.js';
import { build, check, messages } from './telemetry.js';

export const cases: Record<string, MessageCase> = {};
for (const message of messages) {
  cases[message] = { build: () => build(message), check: (data, writer) => check(message, data, writer) };
}
Object.assign(cases, fixtureCases);
