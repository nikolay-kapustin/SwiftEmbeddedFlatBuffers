# Changelog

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
