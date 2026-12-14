# FlatBuffersEmbedded

A FlatBuffers runtime for **Embedded Swift**. The same Swift 6.4 source
targets ARM Cortex-M (`armv6m`), RV32 and `wasm32`.

- **Zero-copy reads.** Readers are borrowed `~Escapable` views over a `Span<UInt8>`.
- **Writes into caller memory.** The builder fills a caller-owned `MutableSpan<UInt8>` from the end.
- **No heap.** Nothing allocates on success or error paths. Every target is compiled with `-no-allocations`, and the final images are audited for allocator symbols.
- **No traps on input.** Every range, offset and narrowing is checked before use. Failures are typed (`throws(FlatBufferError)`) and carry a stable numeric code.
- **Interoperable** with the official `flatc` and JS/TS implementations: classic 32-bit offsets, plain and size-prefixed messages, file identifiers.

> **Status: stage 3 of 6.** Implemented so far: the package, wire types, error codes, checked ranges, little-endian scalars, `BufferReader`, root and vtable resolution, `TableReader` with scalar fields, defaults, optionals and child tables, and `FlatBufferBuilder` with tables, scalar and reference fields, plain and size-prefixed framing and file identifiers. Strings, vectors, structs, unions and the verifier follow in stages 4–5. The API is not stable yet.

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

The root check does not validate the whole message. A full graph check
(`verifyRoot`) arrives in stage 5.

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
- Any error of a mutating call (wrong state, slot, offset, or not enough space) puts the builder in a failed state. Nothing is published until `reset()`. `abandon()` does the same on purpose.
- `finishedBytes()` borrows the builder, so the compiler rejects `reset()` and further writes while the bytes are in use. With Swift 6.4.3 a local `let` of the bytes keeps the borrow until the end of its scope: read them in a nested `do { }` block before `reset()`.

## Requirements

- Swift 6.4 or later. The package uses `Span`, `MutableSpan`, `InlineArray`, value generics and the experimental `Lifetimes` feature.
- Host: macOS 26 or later, or Linux.
- Embedded: compile every module with `-enable-experimental-feature Embedded -wmo`. See `Scripts/build-embedded.sh`.
- Embedded ARM: the platform runtime must provide the RTABI memory helpers (`__aeabi_memcpy`, `__aeabi_memclr4`, …) that the compiler emits. `Integration/MCU/support/runtime.c` has a minimal version.

## Building and testing

All reproducible builds and tests run in Podman. The host needs only Git, a
POSIX shell and a running Podman. From a clean clone:

```sh
sh Scripts/podman-test.sh image      # build localhost/flatbuffers-embedded:dev
sh Scripts/podman-test.sh all        # everything below
sh Scripts/podman-test.sh fixtures   # regenerate flatc fixtures into artifacts/fixtures/
sh Scripts/podman-test.sh host       # swift test, debug and release (Linux)
sh Scripts/podman-test.sh interop    # Swift builder <-> flatc for every fixture
sh Scripts/podman-test.sh embedded   # armv6m / riscv32 / wasm32 with -no-allocations,
                                     # plus lifetime compile checks
sh Scripts/podman-test.sh wasm       # smoke probe in Node.js
sh Scripts/podman-test.sh cortex-m0  # smoke probe in qemu-system-arm -M microbit
sh Scripts/podman-test.sh rv32       # smoke probe in qemu-system-riscv32 -M virt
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

## Layout

| Path | Purpose |
|---|---|
| `Sources/FlatBuffersCore/` | The runtime. Swift only, with no dependencies, I/O or global mutable state. |
| `Tests/FlatBuffersCoreTests/` | Host tests (Swift Testing). |
| `Integration/Schema/`, `Interop/fixtures/` | Reference schemas, JSON inputs and the `flatc` binaries built from them. `Scripts/generate-fixtures.sh` regenerates them in Podman, and the `host` profile checks that they are reproducible. |
| `Integration/CompileChecks/` | Positive and negative compile checks for lifetimes, exclusivity and typed offsets. |
| `Integration/Host/` | `FixtureTool`: host utility that builds and checks the fixtures through the public API, for the exchange with `flatc` (`Scripts/test-interop.sh`). |
| `Integration/Probe/`, `Integration/MCU/`, `Integration/Wasm/` | Smoke images for QEMU and Node.js. |
| `Containers/` | Build image recipe and the toolchain lock. |
| `Scripts/` | Podman runner, embedded build, compile checks and probes. |

## License

MIT. See [LICENSE](LICENSE).
