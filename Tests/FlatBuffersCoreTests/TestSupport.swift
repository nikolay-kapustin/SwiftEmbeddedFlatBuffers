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

// MARK: - Stage 4: Collections.fbs

/// "COLL", the identifier of `Collections.fbs`.
let collectionsID = FileIdentifier(0x43, 0x4F, 0x4C, 0x4C)

/// Slots of `Integration/Schema/Collections.fbs`.
enum CollSlot {
    static let name = 0, empty = 1, nul = 2, multi = 3, u8s = 4, i16s = 5
    static let u64s = 6, emptyU64s = 7, f64s = 8, bools = 9, names = 10
    static let items = 11, mixed = 12, nested = 13, wide = 14, points = 15
    static let padded = 16, wides = 17, missing = 18, missingVec = 19
    static let count = 20
}

/// Struct layouts of Collections.fbs: (size, alignment) and field offsets.
enum Layout {
    enum Mixed { static let size = 12, align = 4, a = 0, b = 4, c = 8 }
    enum Nested { static let size = 20, align = 4, m = 0, tag = 12, arr = 14 }
    enum Wide { static let size = 16, align = 16, v = 0, k = 8 }
    enum Padded { static let size = 8, align = 4, u = 0, b = 4 }
    enum Vec3 { static let size = 12, align = 4, x = 0, y = 4, z = 8 }
}

enum CollectionsKind {}
enum CollItemKind {}
enum Vec3Kind {}
enum PaddedKind {}
enum WideKind {}

/// UTF-8 bytes of a Swift string literal (test side only).
func utf8(_ s: String) -> [UInt8] { Array(s.utf8) }

/// Builds the data of `Interop/fixtures/collections.json`.
func buildCollections<let N: Int>(_ b: inout FlatBufferBuilder<N>) throws(FlatBufferError) {
    typealias S = CollSlot
    let name = try b.createString(utf8("FlatBuffers").span)
    let empty = try b.createString([UInt8]().span)
    let nul = try b.createString([0x61, 0x00, 0x62].span)
    let multi = try b.createString(utf8("Привет, 世界 😀").span)
    let u8s = try b.createVector([UInt8(0), 1, 127, 128, 255].span)
    let i16s = try b.createVector([Int16.min, -1, 0, 1, .max].span)
    let u64s = try b.createVector([UInt64(0), 9_007_199_254_740_993, .max].span)
    let emptyU64s = try b.createVector([UInt64]().span)
    let f64s = try b.createVector([-0.0, 1.5, -2.25].span)
    let bools = try b.createVector([true, false, true].span)
    let n0 = try b.createString(utf8("alpha").span)
    let n1 = try b.createString([UInt8]().span)
    let n2 = try b.createString(utf8("γ").span)
    let names = try b.createStringVector([n0, n1, n2].span)

    var items: [Offset<CollItemKind>] = []
    for (id, text) in [(UInt32(1), "one"), (2, nil), (3, "")] as [(UInt32, String?)] {
        let s = try text.map { t throws(FlatBufferError) in try b.createString(utf8(t).span) }
        try b.startTable(fieldCount: 2)
        try b.add(slot: 0, value: id, default: 0)
        if let s { try b.addOffset(slot: 1, target: s) }
        items.append(try b.endTable(as: CollItemKind.self))
    }
    let itemVector = try b.createTableVector(items.span)

    var point = try StructBuffer<12>()
    try b.startStructVector(count: 2, size: Layout.Vec3.size, alignment: Layout.Vec3.align)
    for (x, y, z) in [(Float32(-1.5), Float32(0), Float32(0.25)), (1, 2, 3)] {  // last first
        point.clear()
        try point.store(x, at: Layout.Vec3.x)
        try point.store(y, at: Layout.Vec3.y)
        try point.store(z, at: Layout.Vec3.z)
        try b.appendStruct(&point)
    }
    let points = try b.endStructVector(as: Vec3Kind.self)

    var padded: [StructBuffer<8>] = []
    for (u, v) in [(UInt32(1), UInt8(2)), (3, 4), (5, 6)] {
        var e = try StructBuffer<8>()
        try e.store(u, at: Layout.Padded.u)
        try e.store(v, at: Layout.Padded.b)
        padded.append(e)
    }
    let paddedVector = try b.createStructVector(padded.span, alignment: Layout.Padded.align, as: PaddedKind.self)

    var wides: [StructBuffer<16>] = []
    for (v, k) in [(UInt64(1), Int8(1)), (2, -2)] {
        var e = try StructBuffer<16>()
        try e.store(v, at: Layout.Wide.v)
        try e.store(k, at: Layout.Wide.k)
        wides.append(e)
    }
    let wideVector = try b.createStructVector(wides.span, alignment: Layout.Wide.align, as: WideKind.self)

    var mixed = try StructBuffer<12>()
    try mixed.store(UInt8.max, at: Layout.Mixed.a)
    try mixed.store(UInt32.max, at: Layout.Mixed.b)
    try mixed.store(UInt16.max, at: Layout.Mixed.c)
    var nested = try StructBuffer<20>()
    try nested.store(UInt8(1), at: Layout.Nested.m + Layout.Mixed.a)
    try nested.store(UInt32(2), at: Layout.Nested.m + Layout.Mixed.b)
    try nested.store(UInt16(3), at: Layout.Nested.m + Layout.Mixed.c)
    try nested.store(Int8(-1), at: Layout.Nested.tag)
    for (i, v) in [UInt16(10), 20, 30].enumerated() {
        try nested.store(v, at: Layout.Nested.arr + 2 * i)
    }
    var wide = try StructBuffer<16>()
    try wide.store(UInt64.max, at: Layout.Wide.v)
    try wide.store(Int8.min, at: Layout.Wide.k)

    try b.startTable(fieldCount: S.count)
    try b.addStruct(slot: S.wide, buffer: &wide, alignment: Layout.Wide.align)
    try b.addOffset(slot: S.name, target: name)
    try b.addOffset(slot: S.empty, target: empty)
    try b.addOffset(slot: S.nul, target: nul)
    try b.addOffset(slot: S.multi, target: multi)
    try b.addOffset(slot: S.u8s, target: u8s)
    try b.addOffset(slot: S.i16s, target: i16s)
    try b.addOffset(slot: S.u64s, target: u64s)
    try b.addOffset(slot: S.emptyU64s, target: emptyU64s)
    try b.addOffset(slot: S.f64s, target: f64s)
    try b.addOffset(slot: S.bools, target: bools)
    try b.addOffset(slot: S.names, target: names)
    try b.addOffset(slot: S.items, target: itemVector)
    try b.addOffset(slot: S.points, target: points)
    try b.addOffset(slot: S.padded, target: paddedVector)
    try b.addOffset(slot: S.wides, target: wideVector)
    try b.addStruct(slot: S.nested, buffer: &nested, alignment: Layout.Nested.align)
    try b.addStruct(slot: S.mixed, buffer: &mixed, alignment: Layout.Mixed.align)
    let root = try b.endTable(as: CollectionsKind.self)
    try b.finish(root: root, identifier: collectionsID)
}

/// Bytes of a string view, copied.
func array(_ view: FBStringView) -> [UInt8] { array(view.utf8) }

/// Every value of a Collections message as text, for comparing messages
/// that differ only in layout. Floats are compared by bit pattern.
func collectionsSnapshot(_ t: TableReader) throws -> [String] {
    typealias S = CollSlot
    var out: [String] = []
    for slot in [S.name, S.empty, S.nul, S.multi, S.missing] {
        if let view = try t.string(slot: slot) {
            out.append("s\(slot)=\(array(view))")
        } else {
            out.append("s\(slot)=nil")
        }
    }
    func scalars<T: FlatBufferScalar>(_: T.Type, _ slot: Int, _ map: (T) -> String) throws -> String {
        guard let v = try t.vector(of: T.self, slot: slot) else { return "v\(slot)=nil" }
        return "v\(slot)=" + (try (0 ..< v.count).map { try map(v.element(at: $0)) }).joined(separator: ",")
    }
    out.append(try scalars(UInt8.self, S.u8s) { "\($0)" })
    out.append(try scalars(Int16.self, S.i16s) { "\($0)" })
    out.append(try scalars(UInt64.self, S.u64s) { "\($0)" })
    out.append(try scalars(UInt64.self, S.emptyU64s) { "\($0)" })
    out.append(try scalars(Float64.self, S.f64s) { "\($0.bitPattern)" })
    out.append(try scalars(Bool.self, S.bools) { "\($0)" })
    out.append(try scalars(Int32.self, S.missingVec) { "\($0)" })
    if let names = try t.stringVector(slot: S.names) {
        out.append("names=" + (try (0 ..< names.count).map { "\(array(try names.string(at: $0)))" }).joined(separator: ","))
    }
    if let items = try t.tableVector(of: CollItemKind.self, slot: S.items) {
        for i in 0 ..< items.count {
            let item = try items.table(at: i)
            var name = "nil"
            if let view = try item.string(slot: 1) { name = "\(array(view))" }
            out.append("item\(i)=\(try item.uint32(slot: 0)),\(name)")
        }
    }
    if let m = try t.structField(slot: S.mixed, size: Layout.Mixed.size, alignment: Layout.Mixed.align) {
        out.append("mixed=\(try m.scalar(UInt8.self, at: 0)),\(try m.scalar(UInt32.self, at: 4)),\(try m.scalar(UInt16.self, at: 8)),\(array(m.bytes))")
    }
    if let n = try t.structField(slot: S.nested, size: Layout.Nested.size, alignment: Layout.Nested.align) {
        let m = try n.nested(at: Layout.Nested.m, size: Layout.Mixed.size, alignment: Layout.Mixed.align)
        let arr = try (0 ..< 3).map { try n.scalar(UInt16.self, at: Layout.Nested.arr + 2 * $0) }
        out.append("nested=\(try m.scalar(UInt8.self, at: 0)),\(try m.scalar(UInt32.self, at: 4)),\(try m.scalar(UInt16.self, at: 8)),\(try n.scalar(Int8.self, at: Layout.Nested.tag)),\(arr),\(array(n.bytes))")
    }
    if let w = try t.structField(slot: S.wide, size: Layout.Wide.size, alignment: Layout.Wide.align) {
        out.append("wide=\(try w.scalar(UInt64.self, at: 0)),\(try w.scalar(Int8.self, at: 8)),\(array(w.bytes))")
    }
    if let p = try t.structVector(of: Vec3Kind.self, slot: S.points, size: 12, alignment: 4) {
        for i in 0 ..< p.count {
            let e = try p.structElement(at: i)
            out.append("point\(i)=" + (try [0, 4, 8].map { "\(try e.scalar(Float32.self, at: $0).bitPattern)" }).joined(separator: ","))
        }
    }
    if let p = try t.structVector(of: PaddedKind.self, slot: S.padded, size: 8, alignment: 4) {
        for i in 0 ..< p.count { out.append("padded\(i)=\(array(try p.structElement(at: i).bytes))") }
    }
    if let w = try t.structVector(of: WideKind.self, slot: S.wides, size: 16, alignment: 16) {
        for i in 0 ..< w.count { out.append("wides\(i)=\(array(try w.structElement(at: i).bytes))") }
    }
    return out
}
