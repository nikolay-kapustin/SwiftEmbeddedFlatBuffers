# FlatBuffersEmbedded

A FlatBuffers runtime for **Embedded Swift**. The same Swift 6.4 source
targets ARM Cortex-M (`armv6m`), RV32 and `wasm32`.

- **Zero-copy reads.** Readers are borrowed `~Escapable` views over a `Span<UInt8>`.
- **Writes into caller memory.** The builder fills a caller-owned `MutableSpan<UInt8>` from the end.
- **No heap.** Nothing allocates on success or error paths. Every target is compiled with `-no-allocations`, and the final images are audited for allocator symbols.
- **No traps on input.** Every range, offset and narrowing is checked before use. Failures are typed (`throws(FlatBufferError)`) and carry a stable numeric code.
- **Interoperable** with the official `flatc` and JS/TS implementations: classic 32-bit offsets, plain and size-prefixed messages, file identifiers.

> **Status: stage 5 of 6.** Implemented so far: the package, wire types, error codes, checked ranges, little-endian scalars, `BufferReader`, root and vtable resolution, `TableReader` with scalar fields, defaults, optionals and child tables, strings, vectors (scalars, strings, tables, structs), inline structs, unions and union vectors of tables, the full iterative verifier, and `FlatBufferBuilder` with tables, strings, vectors, structs, unions, plain and size-prefixed framing and file identifiers. The JS exchange and the release matrix follow in stage 6. The API is not stable yet.

## Usage

```swift
// Package.swift
.package(url: "https://github.com/nikolay-kapustin/SwiftEmbeddedFlatBuffers.git", branch: "main"),
// target dependency
.product(name: "FlatBuffersEmbedded", package: "SwiftEmbeddedFlatBuffers"),
// consumers of the view types also need:
swiftSettings: [.enableExperimentalFeature("Lifetimes")]
```

```swift
import FlatBuffersCore

func readWord(_ bytes: Span<UInt8>) throws(FlatBufferError) -> UInt32 {
    let reader = BufferReader(bytes)            // borrows, never copies
    return try reader.read(UInt32.self, at: 4)  // range-checked, byte-wise LE load
}
```

### Reading a table

```swift
// table Sample { value:ushort; } root_type Sample; file_identifier "TEST";
@_lifetime(copy bytes)
func sampleRoot(_ bytes: Span<UInt8>) throws(FlatBufferError) -> TableReader {
    try BufferReader(bytes).root(
        framing: .plain,                               // or .sizePrefixed
        identifier: FileIdentifier(0x54, 0x45, 0x53, 0x54))  // nil: not checked
}

let value = try sampleRoot(bytes).uint16(slot: 0, default: 0)  // 42
```

`root` checks the frame, the identifier, the root offset and the root
table's vtable. Each field is checked when it is read:

- `slot` is the field ID in the schema, starting at 0.
- `uint16(slot:default:)` and the other scalar accessors return the schema default when the field is absent.
- `optionalUInt16(slot:)` and the other optional accessors return `nil` when the field is absent. An explicitly written zero stays a value.
- `has(slot:)` tells whether the vtable stores the field.
- `table(slot:)` returns a child table, or `nil` when the field is absent. `requiredTable(slot:)` throws `missingRequiredField` instead.
- A corrupted field always throws.

The root check does not validate the whole message: each accessor checks
only what it reads. Before trusting a whole message, verify it (below).

The scalars are `Bool`, `Int8`…`UInt64`, `Float32` and `Float64`, all
conforming to `FlatBufferScalar`. They convert to and from the wire through
bit patterns, so `−0`, NaN payloads and subnormals round-trip exactly.

### Building a message

```swift
enum SampleKind {}  // marker type: keeps offsets of different tables apart

var storage = InlineArray<64, UInt8>(repeating: 0)   // owned by the caller
var builder = try FlatBufferBuilder<1>(storage.mutableSpan)  // N = max slots per table
try builder.startTable(fieldCount: 1)
try builder.add(slot: 0, value: UInt16(42), default: 0)  // skipped if bitwise == default
let root = try builder.endTable(as: SampleKind.self)     // Offset<SampleKind>
try builder.finish(root: root, framing: .plain,
                   identifier: FileIdentifier(0x54, 0x45, 0x53, 0x54))
let bytes = try builder.finishedBytes()  // the 24-byte message, borrowed from builder
```

The builder writes from the end of the storage towards its start. Only
the finished frame is published; the free space on the left is never part
of it. `N` bounds the slots of one table (gaps included), not the number of
tables; the builder costs `4 × N` bytes plus a few counters.

- Children are finished before their parent: `addOffset(slot:target:)` takes the `Offset` returned by an earlier `endTable`. Only one table is open at a time.
- `add(slot:value:default:)` skips a value whose bit pattern equals the default. `−0.0` against a default of `0` is therefore written, unlike in `flatc`. `add(slot:value:)` always writes, and `addOptional(slot:value:)` skips only `nil`.
- Every table gets its own vtable. The reader also accepts vtables shared by `flatc`.
- Any error of a mutating call (wrong state, slot, offset, invalid UTF-8, or not enough space) puts the builder in a failed state. Nothing is published until `reset()`. `abandon()` does the same on purpose.
- `finishedBytes()` borrows the builder, so the compiler rejects `reset()` and further writes while the bytes are in use. With Swift 6.4.3 a local `let` of the bytes keeps the borrow until the end of its scope: read them in a nested `do { }` block before `reset()`.

### Strings, vectors and structs

```swift
// struct Point { x:int; y:int; tag:ushort; }   (size 12, alignment 4)
// table Shape { name:string; path:[Point]; weights:[float]; labels:[string]; origin:Point; }
enum PointKind {}
var point = try StructBuffer<12>()                         // all zero, no heap

let name = try builder.createString(nameUTF8)              // Span<UInt8>, validated as UTF-8
let weights = try builder.createVector(floats.span)        // Offset<VectorRef<Float32>>
let labels = try builder.createStringVector(names.span)    // [Offset<StringRef>]
try builder.startStructVector(count: 2, size: 12, alignment: 4)
for p in pointsReversed {                                  // last element first
    point.clear()
    try point.store(p.x, at: 0); try point.store(p.y, at: 4); try point.store(p.tag, at: 8)
    try builder.appendStruct(&point)                        // exactly 12 bytes
}
let path = try builder.endStructVector(as: PointKind.self)
try point.store(Int32(7), at: 0)
try builder.startTable(fieldCount: 5)
try builder.addOffset(slot: 0, target: name)
try builder.addOffset(slot: 1, target: path)
try builder.addOffset(slot: 2, target: weights)
try builder.addOffset(slot: 3, target: labels)
try builder.addStruct(slot: 4, buffer: &point, alignment: 4)
```

Strings, vectors and the elements of a struct vector are finished before
the table that refers to them, like child tables. A struct is built in a
`StructBuffer<Size>` by its generated binding: `store(_:at:)` checks the
range, then the natural alignment of the field, and writes little-endian;
padding stays zero. The builder copies exactly `Size` bytes and never
changes the buffer; it is passed `inout` only to avoid a hidden copy of
`Size` bytes on the stack, which Swift 6.4 makes for a `borrowing` buffer.

Reading returns borrowed views; nothing is copied:

- `string(slot:)` returns an `FBStringView`: its `utf8` span excludes the terminating NUL and may contain inner NULs. The accessor checks the bounds and the terminator only; `validatedUTF8()` checks UTF-8 on demand.
- `vector(of: UInt64.self, slot:)`, `stringVector(slot:)`, `tableVector(of:slot:)` and `structVector(of:slot:size:alignment:)` return a `VectorReader`. The count is checked against the message once; each `element(at:)`, `string(at:)`, `table(at:)` or `structElement(at:)` checks the index and its own target.
- `structField(slot:size:alignment:)` returns a `StructView` of exactly `size` bytes; `scalar(_:at:)` and `nested(at:size:alignment:)` read its fields.
- Alignment is checked relative to the start of the message, so a message may start at any address.

### Unions

A union is a tag slot and a value slot. In this version its members are
tables. Reading returns `nil` for NONE and the raw tag otherwise; the
binding switches on the tag before interpreting the target, so a tag of a
newer schema is never read as a known table:

```swift
if let event = try frame.union(typeSlot: 22, valueSlot: 23) {
    switch event.tag {
    case 1: let reading = try event.table()   // Reading
    case 2: let alarm = try event.table()     // Alarm
    default: break                            // unknown: kept raw
    }
}
```

A tag without a value, a value without a tag or a zero value word is
`invalidUnion`. Union vectors (`unionVector(typeSlot:valueSlot:)`) need
both vectors with the same count; NONE elements are a zero word with tag 0.

Writing takes one choice value, so NONE never carries a reference. Table
kinds of union members declare `TableKind`; strings and vectors cannot be
passed:

```swift
enum ReadingKind: TableKind {}
let choice = try UnionOffset<EventUnion>(tag: 1, target: reading)
try builder.addUnion(typeSlot: 22, valueSlot: 23, value: choice)   // nil = NONE
let list = try builder.createUnionVector(choices.span)               // no NONE elements
try builder.addUnionVector(typeSlot: 3, valueSlot: 4, vector: list)
```

Each of these calls checks the slots, the targets and the space for both
parts before its first write, so `bufferTooSmall` never leaves half a union.
Before `endTable`, `hasField(_:)` tells a binding whether a `required` slot
has been written.

### Verifying a whole message

`FlatBufferVerifier<Schema, D>` walks every reachable table, every vector
element and every union with an explicit stack of `D` frames (20 bytes
each, no recursion). It checks every known field, required fields and the
full UTF-8 of every string. The schema is two `switch` functions
(`VerificationSchema`), emitted by the generator:

```swift
let summary = try FlatBufferVerifier<TelemetrySchema, 8>.verifyRoot(
    bytes, rootType: TelemetrySchema.frame, identifier: telemetryIdentifier,
    limits: VerificationLimits(maxDepth: 8, maxObjects: 256, maxBytes: 4096))
```

The budgets count every visit, repeated references included, so a small
message that references the same child many times cannot make the check
long: past a budget it throws `verificationLimit`. A string is paid for
before its bytes are walked. Fields, enum values and
union tags of newer schemas are not checked; unknown tags are counted in
the summary. `Integration/Schema/TelemetryBindings.swift` shows bindings in
the shape the generator is expected to emit.

## Requirements

- Swift 6.4 or later. The package uses `Span`, `MutableSpan`, `InlineArray`, value generics and the experimental `Lifetimes` feature.
- Host: macOS 26 or later, or Linux.
- Embedded: compile every module with `-enable-experimental-feature Embedded -wmo`. See `Scripts/build-embedded.sh`.
- Embedded ARM: the platform runtime must provide the RTABI helpers that the compiler emits: memory (`__aeabi_memcpy`, `__aeabi_memclr4`, …) and, on ARMv6-M, the 64-bit multiply `__aeabi_lmul` used by overflow-checked size arithmetic. compiler-rt and libgcc have them; `Integration/MCU/support/runtime.c` has a minimal version.

## Building and testing

All reproducible builds and tests run in Podman. The host needs only Git, a
POSIX shell and a running Podman. From a clean clone:

```sh
sh Scripts/podman-test.sh image      # build localhost/flatbuffers-embedded:dev
sh Scripts/podman-test.sh all        # everything below
sh Scripts/podman-test.sh fixtures   # regenerate flatc fixtures into artifacts/fixtures/
sh Scripts/podman-test.sh host       # swift test, debug and release (Linux)
sh Scripts/podman-test.sh interop    # Swift builder <-> flatc for every fixture
sh Scripts/podman-test.sh union-ts   # union vectors: core <-> flatc <-> TypeScript
sh Scripts/podman-test.sh embedded   # armv6m / riscv32 / wasm32 with -no-allocations,
                                     # plus lifetime compile checks
sh Scripts/podman-test.sh wasm       # smoke probe in Node.js and the exchange with JS
sh Scripts/podman-test.sh cortex-m0  # smoke probe in qemu-system-arm -M microbit,
                                     # with the peak stack of each probe
sh Scripts/podman-test.sh rv32       # smoke probe in qemu-system-riscv32 -M virt, same
sh Scripts/podman-test.sh esp32c6    # RAM image for an ESP32-C6 board: build, audit, code size
```

The same probes run on a real ESP32-C6 from RAM; its flash is never
written, and a reset starts the firmware that was there. The loader needs
only the system Python 3 on the host:

```sh
sh Scripts/podman-test.sh esp32c6
python3 -I Scripts/esp32c6-run.py /dev/cu.usbmodemXXXX   # the port must be free
```

Tests run with `--network=none`, with the sources mounted read-only and no
privileges. Results go to `artifacts/<profile>/`: objects, link maps, symbol
lists, disassembly and run logs.

Tool versions and checksums are pinned in `Containers/toolchain.lock`: the
Swift base image digest, the Wasm SDK, Node.js, `flatc` (built from source)
and the Ubuntu packages.

If a Swift 6.4 toolchain is installed locally, `swift test` and
`sh Scripts/build-embedded.sh` also work without the container, for quick
iteration.

GitHub Actions (`.github/workflows/ci.yml`) builds the same image and runs
the same `sh Scripts/podman-test.sh all` on linux/amd64. It also checks the
rules of `.gitignore` (`sh Scripts/check-ignore.sh`). Binaries, inputs, schemas
and logs are kept in `artifacts/<profile>/`, after a failed run too.

## What is verified where

| Platform | Level |
|---|---|
| RV32IMAC | Real ESP32-C6, running from SRAM, and QEMU |
| ARMv6-M, Cortex-M0 | QEMU only, no real hardware yet |
| wasm32 | Node.js |
| Linux | Native tests in Podman, debug and release |

Limits and measurements are in [Integration/targets.md](Integration/targets.md).

## Layout

| Path | Purpose |
|---|---|
| `Sources/FlatBuffersCore/` | The runtime. Swift only, with no dependencies, I/O or global mutable state. |
| `Tests/FlatBuffersCoreTests/` | Host tests (Swift Testing). |
| `Integration/Schema/`, `Interop/fixtures/` | Reference schemas, JSON inputs and the `flatc` binaries built from them. `Scripts/generate-fixtures.sh` regenerates them in Podman, and the `host` profile checks that they are reproducible. `TelemetryBindings.swift` is the hand-written, generator-shaped binding of `Telemetry.fbs` (module `TelemetryBindings`). |
| `Integration/CompileChecks/` | Positive and negative compile checks for lifetimes, exclusivity and typed offsets. |
| `Integration/Host/` | `FixtureTool`: host utility that builds and checks the fixtures through the public API, for the exchange with `flatc` (`Scripts/test-interop.sh`). |
| `Integration/Fixtures/` | Verification schemas of all 15 official fixtures, shared by the host tool, the Wasm exchange and the corpus. Every official input passes full verification before anything is decoded. |
| `Integration/Corpus/` | Corrupted-message corpus: 32418 damaged copies of `flatc` messages, verified and read in the host tests and in every image; all outcomes must match the recorded digests. Investigate a mismatch before changing a digest. |
| `Integration/UnionVectorTS/` | Union vector exchange between the core, `flatc` and TypeScript (generated accessors and npm `flatbuffers`). |
| `Integration/Probe/`, `Integration/MCU/`, `Integration/Wasm/` | Smoke images for QEMU, Node.js and the ESP32-C6 board. `Integration/Wasm/exports.c`, `Exports.swift` and `WasmFixtures.swift` are the Wasm ↔ JS exchange module. |
| `Integration/targets.md` | Targets, tool versions, flags, and the stack, code and time budget of the ESP32-C6, which the scripts enforce. |
| `Interop/src/` | TypeScript side of the exchange: official `flatc --ts` classes and npm `flatbuffers`. All 15 fixtures go through files and through Wasm memory. |
| `Containers/` | Build image recipe and the toolchain lock. |
| `Scripts/` | Podman runner, embedded build, compile checks and probes. |

## License

MIT. See [LICENSE](LICENSE).
