// Host-only helpers. Test code may use Array and existentials; none of it
// is linked into firmware.

import Foundation
@testable import FlatBuffersCore

/// Copies a borrowed span into an array for comparison.
func array(_ span: Span<UInt8>) -> [UInt8] {
    var out: [UInt8] = []
    out.reserveCapacity(span.count)
    for i in span.indices { out.append(span[i]) }
    return out
}

/// Little-endian bytes of an unsigned value of `width` bytes.
func le(_ value: UInt64, width: Int) -> [UInt8] {
    (0 ..< width).map { UInt8(truncatingIfNeeded: value >> (8 * UInt64($0))) }
}

/// One step of a scripted writer session.
enum WriterOp {
    case push(any FlatBufferScalar)
    case pushAligned(any FlatBufferScalar)
    case prep(alignment: Int, extra: Int, block: Int)
    case zeros(Int)
    case bytes([UInt8])
    case overwriteInt32(Int32, distance: Int)
    case reset
}

/// Result of a scripted writer session over guarded storage.
struct WriterRun {
    /// Published range `head ..< C`, copied.
    var written: [UInt8]
    /// Whole storage including guard bytes, copied after the session.
    var storage: [UInt8]
    /// First error, after which the script stopped.
    var error: FlatBufferError?
    /// Index of the failing op, if any.
    var failedOp: Int?
    var used: Int
    var maxAlign: Int
    /// `used` and `maxAlign` immediately before the failing op.
    var usedBeforeFailure: Int?
    var maxAlignBeforeFailure: Int?
}

private func apply<T: FlatBufferScalar>(
    _ value: T, aligned: Bool, to writer: inout BackwardWriter
) throws(FlatBufferError) {
    if aligned { try writer.pushAligned(value) } else { try writer.push(value) }
}

/// Runs `ops` on a writer whose capacity is surrounded by `guardBytes`
/// sentinel bytes on both sides of a storage pre-filled with `fill`.
func runWriter(
    capacity: Int, fill: UInt8 = 0xEE, guardBytes: Int = 8, _ ops: [WriterOp]
) -> WriterRun {
    var storage = [UInt8](repeating: fill, count: capacity + 2 * guardBytes)
    var run = WriterRun(written: [], storage: [], error: nil, used: 0, maxAlign: 0)
    do {
        var whole = storage.mutableSpan
        let inner = whole._mutatingExtracting(guardBytes ..< guardBytes + capacity)
        do throws(FlatBufferError) {
            var writer = try BackwardWriter(inner)
            for (index, op) in ops.enumerated() {
                let used = writer.used, maxAlign = writer.maxAlign
                do throws(FlatBufferError) {
                    switch op {
                    case .push(let v): try apply(v, aligned: false, to: &writer)
                    case .pushAligned(let v): try apply(v, aligned: true, to: &writer)
                    case .prep(let a, let e, let b):
                        try writer.prep(alignment: a, extra: e, blockBytes: b)
                    case .zeros(let n): try writer.pushZeros(n)
                    case .bytes(let b): try writer.pushBytes(b.span)
                    case .overwriteInt32(let v, let d): try writer.overwrite(v, atDistance: d)
                    case .reset: writer.reset()
                    }
                } catch {
                    run.error = error
                    run.failedOp = index
                    run.usedBeforeFailure = used
                    run.maxAlignBeforeFailure = maxAlign
                    break
                }
            }
            run.used = writer.used
            run.maxAlign = writer.maxAlign
            run.written = array(writer.writtenBytes())
        } catch {
            run.error = error
        }
    }
    run.storage = storage
    return run
}

/// Reference bytes of the §4.5 sample `table Sample { value:ushort; }`,
/// root Sample, identifier "TEST", value 42, no prefix.
let sampleMessage: [UInt8] = [
    0x10, 0x00, 0x00, 0x00,  // root T = 16
    0x54, 0x45, 0x53, 0x54,  // "TEST"
    0x00, 0x00,              // padding
    0x06, 0x00, 0x08, 0x00, 0x06, 0x00,  // vBytes=6, objectBytes=8, slot0=6
    0x06, 0x00, 0x00, 0x00,  // soffset: V = 16 − 6 = 10
    0x00, 0x00,              // padding
    0x2A, 0x00,              // UInt16(42) at T + 6
]

/// The §4.5 sample built with writer primitives only, following §4.2–4.5
/// step by step (the table builder itself arrives in stage 3).
var sampleOps: [WriterOp] { [
    .pushAligned(UInt16(42)),                 // field, used = 2
    .pushAligned(Int32(0)),                   // soffset placeholder, t = 8
    .pushAligned(UInt16(6)),                  // slot 0 = t − 2
    .pushAligned(UInt16(8)),                  // objectBytes = t − startUsed
    .pushAligned(UInt16(6)),                  // vBytes = 4 + 2 × 1, v = 14
    .overwriteInt32(6, distance: 8),          // s = v − t
    .prep(alignment: 4, extra: 8, block: 8),  // H = 4 + idBytes
    .bytes([0x54, 0x45, 0x53, 0x54]),          // ID, used = 20
    .push(UInt32(20 + 4 - 8)),                // root: u + 4 − d
] }

// MARK: - Stage 2: message images and table access

/// "TEST", the identifier of `Sample.fbs`.
let testID = FileIdentifier(0x54, 0x45, 0x53, 0x54)
/// "FLDS", the identifier of `Fields.fbs`.
let fieldsID = FileIdentifier(0x46, 0x4C, 0x44, 0x53)
/// "ITEM", the identifier of both evolution schemas.
let itemID = FileIdentifier(0x49, 0x54, 0x45, 0x4D)

/// Slots of `Integration/Schema/Fields.fbs`.
enum FieldsSlot {
    static let b = 0, i8 = 1, u8 = 2, i16 = 3, u16 = 4, i32 = 5, u32 = 6
    static let i64 = 7, u64 = 8, f32 = 9, f64 = 10, seven = 11, maybe = 12
    static let child = 13, other = 14
}

/// Mutable byte image with little-endian stores, for hand-made messages.
struct Image {
    var bytes: [UInt8]
    init(count: Int) { bytes = [UInt8](repeating: 0, count: count) }
    init(_ bytes: [UInt8]) { self.bytes = bytes }

    mutating func put<T: FixedWidthInteger>(_ value: T, at p: Int) {
        for i in 0 ..< MemoryLayout<T>.size {
            bytes[p + i] = UInt8(truncatingIfNeeded: value >> (8 * i))
        }
    }

    func u32(at p: Int) -> UInt32 {
        (0 ..< 4).reduce(0) { $0 | UInt32(bytes[p + $1]) << (8 * UInt32($1)) }
    }

    func i32(at p: Int) -> Int32 { Int32(bitPattern: u32(at: p)) }
}

/// Hand-made message without identifier: `[root][vtable @4][pad][table]`.
/// The table starts on an 8-byte boundary, so field offset `f` aligned to
/// a width keeps `T + f` aligned. `fields` are raw bytes at offsets from T.
struct HandTable {
    var image: Image
    let vtable = 4
    let table: Int

    init(slots: [UInt16], objectBytes: Int, fields: [(Int, [UInt8])] = []) {
        let vLen = 4 + 2 * slots.count
        var t = vtable + vLen
        while t % 8 != 0 { t += 1 }
        table = t
        image = Image(count: t + objectBytes)
        image.put(UInt32(t), at: 0)
        image.put(UInt16(vLen), at: vtable)
        image.put(UInt16(objectBytes), at: vtable + 2)
        for (k, slot) in slots.enumerated() { image.put(slot, at: vtable + 4 + 2 * k) }
        image.put(Int32(t - vtable), at: t)
        for (offset, raw) in fields {
            for (i, byte) in raw.enumerated() { image.bytes[t + offset + i] = byte }
        }
    }

    var bytes: [UInt8] { image.bytes }
}

/// Resolves the root of `bytes` and runs `body` on it, returning the first
/// error as a value. The table never leaves the scope of the bytes.
func withRoot<R>(
    _ bytes: [UInt8], framing: Framing = .plain, identifier: FileIdentifier? = nil,
    _ body: (TableReader) throws -> R
) -> Result<R, FlatBufferError> {
    let span = bytes.span
    do {
        let root = try BufferReader(span).root(framing: framing, identifier: identifier)
        return .success(try body(root))
    } catch let error as FlatBufferError {
        return .failure(error)
    } catch {
        // A failed #require inside `body`: already recorded by Testing.
        return .failure(.invalidState)
    }
}

/// The error of `result`, or nil on success.
func failure<R>(_ result: Result<R, FlatBufferError>) -> FlatBufferError? {
    if case .failure(let error) = result { return error }
    return nil
}

/// Reads every slot of `table` at every width (and children up to `depth`)
/// to prove that no input traps. Returns the number of values read.
func walkAll(_ table: TableReader, depth: Int) -> Int {
    var count = 0
    for slot in 0 ..< max(table.slotCount, 1) + 1 {
        if (try? table.has(slot: slot)) == true { count += 1 }
        if (try? table.uint8(slot: slot)) != nil { count += 1 }
        if (try? table.uint16(slot: slot)) != nil { count += 1 }
        if (try? table.uint32(slot: slot)) != nil { count += 1 }
        if (try? table.uint64(slot: slot)) != nil { count += 1 }
        if (try? table.optionalFloat64(slot: slot)) != nil { count += 1 }
        if depth > 0 {
            do throws(FlatBufferError) {
                if let child = try table.table(slot: slot) {
                    count += walkAll(child, depth: depth - 1)
                }
            } catch {}
        }
    }
    return count
}

// MARK: - Stage 3: builder sessions

/// Carries the slot capacity `N` of a builder session into `build`.
struct Slots<let N: Int> {}

/// Result of a builder session over guarded storage.
struct BuildRun {
    /// Finished frame, copied; nil unless `finish` succeeded.
    var bytes: [UInt8]?
    /// First error thrown by the session body (or by the initializer).
    var error: FlatBufferError?
    var state: BuilderState
    /// Writer `used` after the session.
    var used: Int
    /// Whole storage including guard bytes, copied after the session.
    var storage: [UInt8]
}

/// Runs `body` on a builder whose capacity is surrounded by `guardBytes`
/// sentinel bytes on both sides of a storage pre-filled with `fill`.
func build<let N: Int>(
    _: Slots<N>, capacity: Int, fill: UInt8 = 0xEE, guardBytes: Int = 8,
    _ body: (inout FlatBufferBuilder<N>) throws(FlatBufferError) -> Void
) -> BuildRun {
    var storage = [UInt8](repeating: fill, count: capacity + 2 * guardBytes)
    var run = BuildRun(bytes: nil, error: nil, state: .failed, used: 0, storage: [])
    do {
        var whole = storage.mutableSpan
        let inner = whole._mutatingExtracting(guardBytes ..< guardBytes + capacity)
        do throws(FlatBufferError) {
            var builder = try FlatBufferBuilder<N>(inner)
            do throws(FlatBufferError) {
                try body(&builder)
            } catch {
                run.error = error
            }
            run.state = builder.state
            run.used = builder.writer.used
            do throws(FlatBufferError) {
                run.bytes = array(try builder.finishedBytes())
            } catch {}
        } catch {
            run.error = error
        }
    }
    run.storage = storage
    return run
}

/// Marker kinds of the fixture tables.
enum SampleKind {}
enum FieldsKind {}
enum ItemKind {}

/// `{"value":42}` of Sample.fbs, the §4.5 message.
func buildSample<let N: Int>(
    _ b: inout FlatBufferBuilder<N>, framing: Framing = .plain,
    identifier: FileIdentifier? = testID, value: UInt16 = 42
) throws(FlatBufferError) {
    try b.startTable(fieldCount: 1)
    try b.add(slot: 0, value: value, default: 0)
    let root = try b.endTable(as: SampleKind.self)
    try b.finish(root: root, framing: framing, identifier: identifier)
}

/// `{"i32":42}` of Fields.fbs: the child and other tables of fields_values.
func buildFieldsChild<let N: Int>(
    _ b: inout FlatBufferBuilder<N>
) throws(FlatBufferError) -> Offset<FieldsKind> {
    try b.startTable(fieldCount: 15)
    try b.add(slot: FieldsSlot.i32, value: Int32(42), default: 0)
    return try b.endTable(as: FieldsKind.self)
}

/// The data of `Interop/fixtures/fields_values.json`, widest fields first.
func buildFieldsValues<let N: Int>(
    _ b: inout FlatBufferBuilder<N>, framing: Framing = .plain
) throws(FlatBufferError) {
    typealias S = FieldsSlot
    let child = try buildFieldsChild(&b)
    let other = try buildFieldsChild(&b)
    try b.startTable(fieldCount: 15)
    try b.add(slot: S.i64, value: Int64.min, default: 0)
    try b.add(slot: S.u64, value: UInt64.max, default: 0)
    try b.add(slot: S.f64, value: -0.0 as Float64, default: 0)
    try b.addOffset(slot: S.child, target: child)
    try b.addOffset(slot: S.other, target: other)
    try b.add(slot: S.i32, value: Int32.min, default: 0)
    try b.add(slot: S.u32, value: UInt32.max, default: 0)
    try b.add(slot: S.f32, value: 24.5 as Float32, default: 0)
    try b.add(slot: S.seven, value: Int32(7), default: 7)
    try b.add(slot: S.i16, value: Int16.min, default: 0)
    try b.add(slot: S.u16, value: UInt16(42), default: 0)
    try b.addOptional(slot: S.maybe, value: UInt16(0))
    try b.add(slot: S.b, value: true, default: false)
    try b.add(slot: S.i8, value: Int8.min, default: 0)
    try b.add(slot: S.u8, value: UInt8.max, default: 0)
    let root = try b.endTable(as: FieldsKind.self)
    try b.finish(root: root, framing: framing, identifier: fieldsID)
}

/// `{"a":1,"b":2}` with ItemV1.fbs.
func buildItemV1<let N: Int>(_ b: inout FlatBufferBuilder<N>) throws(FlatBufferError) {
    try b.startTable(fieldCount: 2)
    try b.add(slot: 1, value: UInt32(2), default: 0)
    try b.add(slot: 0, value: UInt16(1), default: 0)
    let root = try b.endTable(as: ItemKind.self)
    try b.finish(root: root, identifier: itemID)
}

/// `{"a":3,"b":4,"c":-5,"d":0,"e":{"a":6}}` with ItemV2.fbs, in flatc's
/// order (widest first, equal widths by descending ID): byte-identical.
func buildItemV2<let N: Int>(_ b: inout FlatBufferBuilder<N>) throws(FlatBufferError) {
    try b.startTable(fieldCount: 5)
    try b.add(slot: 0, value: UInt16(6), default: 0)
    let e = try b.endTable(as: ItemKind.self)
    try b.startTable(fieldCount: 5)
    try b.addOffset(slot: 4, target: e)
    try b.add(slot: 2, value: Int32(-5), default: 7)
    try b.add(slot: 1, value: UInt32(4), default: 0)
    try b.addOptional(slot: 3, value: UInt16(0))
    try b.add(slot: 0, value: UInt16(3), default: 0)
    let root = try b.endTable(as: ItemKind.self)
    try b.finish(root: root, identifier: itemID)
}

/// Every scalar value and presence flag of a Fields table and its two
/// children, for comparing messages that differ only in layout.
func fieldsSnapshot(_ t: TableReader) throws -> [String] {
    typealias S = FieldsSlot
    var out: [String] = []
    for slot in 0 ... S.other { out.append("has\(slot)=\(try t.has(slot: slot))") }
    out.append("b=\(try t.bool(slot: S.b))")
    out.append("i8=\(try t.int8(slot: S.i8)) u8=\(try t.uint8(slot: S.u8))")
    out.append("i16=\(try t.int16(slot: S.i16)) u16=\(try t.uint16(slot: S.u16))")
    out.append("i32=\(try t.int32(slot: S.i32)) u32=\(try t.uint32(slot: S.u32))")
    out.append("i64=\(try t.int64(slot: S.i64)) u64=\(try t.uint64(slot: S.u64))")
    out.append("f32=\(try t.float32(slot: S.f32).bitPattern)")
    out.append("f64=\(try t.float64(slot: S.f64).bitPattern)")
    out.append("seven=\(try t.int32(slot: S.seven, default: 7))")
    out.append("maybe=\(String(describing: try t.optionalUInt16(slot: S.maybe)))")
    for slot in [S.child, S.other] {
        if let child = try t.table(slot: slot) {
            out.append("child\(slot)=[\(try fieldsSnapshot(child).joined(separator: ","))]")
        } else {
            out.append("child\(slot)=nil")
        }
    }
    return out
}

/// Runs `body` on a thread with a 16 MiB stack: host tests with a large
/// `N` keep `4 × N` bytes of slots on the stack, beyond the default.
func onLargeStack(_ body: @escaping @Sendable () -> Void) {
    let done = DispatchSemaphore(value: 0)
    let thread = Thread {
        body()
        done.signal()
    }
    thread.stackSize = 16 << 20
    thread.start()
    done.wait()
}
