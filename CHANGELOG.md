# Changelog

## 0.2.0 (2026-12-16)

Faster building of messages. The public API has not changed.

- Building a message is faster on the host: 3.6 → 2.6 µs for the benchmark
  message with the same bindings, with less code and stack on Cortex-M0.
  Checks and error codes are unchanged.
- The Telemetry bindings are `@inlinable`. Bindings in a module of their own
  need it: without it the same message took 9.3 µs.
- `Scripts/benchmark.sh` compares the library with Google's Swift FlatBuffers
  25.9.23 on your machine and prints a Markdown table.

## 0.1.0 (2026-12-16)

First release.

- Zero-copy readers over `Span<UInt8>`: tables, scalars with defaults and
  optionals, strings, structs, vectors, unions and union vectors of tables.
- `FlatBufferBuilder` writing into caller-owned memory, plain and
  size-prefixed, with file identifiers.
- `FlatBufferVerifier`: iterative check of a whole message with depth,
  object and byte budgets.
- No heap and typed errors with stable codes, on ARMv6-M, RV32, wasm32,
  macOS and Linux.
- Checked against `flatc` and npm `flatbuffers` 25.9.23 on 15 messages, with
  32418 corrupted messages, in QEMU, in Node.js and on a real ESP32-C6.

Known limits: no code generator yet; union members are tables only; a union
vector cannot be written with NONE elements; Cortex-M0 is checked in QEMU only.
