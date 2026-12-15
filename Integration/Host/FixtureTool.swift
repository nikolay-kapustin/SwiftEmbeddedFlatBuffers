// Host utility for the interop checks (§6.2): imports and exports binary
// fixtures outside the core. A separate module that uses only the public
// API of FlatBuffersCore (no @testable), built by Scripts/test-interop.sh.
//
//   FixtureTool encode <case> <out.bin>   build the case with the Swift builder
//   FixtureTool check  <case> <in.bin>    read the case and compare its values
//   FixtureTool cases                     list the known cases
//
// The expected values are written here independently of the JSON inputs in
// Interop/fixtures/; exit status 0 = ok, 1 = mismatch or error, 2 = usage.

import FlatBuffersCore
import Foundation

enum SampleKind {}
enum FieldsKind {}
enum ItemKind {}
enum CollectionsKind {}
enum CollItemKind {}
enum StructKind {}

let testID = FileIdentifier(0x54, 0x45, 0x53, 0x54)   // "TEST"
let fieldsID = FileIdentifier(0x46, 0x4C, 0x44, 0x53) // "FLDS"
let itemID = FileIdentifier(0x49, 0x54, 0x45, 0x4D)   // "ITEM"
let collectionsID = FileIdentifier(0x43, 0x4F, 0x4C, 0x4C) // "COLL"

/// Slots of Integration/Schema/Fields.fbs.
enum F {
    static let b = 0, i8 = 1, u8 = 2, i16 = 3, u16 = 4, i32 = 5, u32 = 6
    static let i64 = 7, u64 = 8, f32 = 9, f64 = 10, seven = 11, maybe = 12
    static let child = 13, other = 14
}

struct Mismatch: Error, CustomStringConvertible {
    let description: String
}

/// Fails with `what` unless `condition` holds.
func expect(_ condition: Bool, _ what: @autoclosure () -> String) throws {
    if !condition { throw Mismatch(description: what()) }
}

/// One fixture: how to build it and what a reader must find in it.
struct Case: Sendable {
    let name: String
    let framing: Framing
    let identifier: FileIdentifier
    let encode: @Sendable (inout FlatBufferBuilder<32>) throws(FlatBufferError) -> Void
    let check: @Sendable (TableReader) throws -> Void
    /// Full verification with the case's schema (stage 5 cases).
    var verify: (@Sendable (Span<UInt8>) throws(FlatBufferError) -> VerificationSummary)? = nil
}

// MARK: - Sample.fbs

func encodeSample(_ b: inout FlatBufferBuilder<32>, framing: Framing) throws(FlatBufferError) {
    try b.startTable(fieldCount: 1)
    try b.add(slot: 0, value: UInt16(42), default: 0)
    let root = try b.endTable(as: SampleKind.self)
    try b.finish(root: root, framing: framing, identifier: testID)
}

func checkSample(_ t: TableReader) throws {
    try expect(try t.uint16(slot: 0) == 42, "value != 42")
    try expect(try t.has(slot: 1) == false, "unexpected slot 1")
}

// MARK: - Fields.fbs

func encodeFieldsChild(_ b: inout FlatBufferBuilder<32>) throws(FlatBufferError) -> Offset<FieldsKind> {
    try b.startTable(fieldCount: 15)
    try b.add(slot: F.i32, value: Int32(42), default: 0)
    return try b.endTable(as: FieldsKind.self)
}

func encodeFieldsValues(_ b: inout FlatBufferBuilder<32>) throws(FlatBufferError) {
    let child = try encodeFieldsChild(&b)
    let other = try encodeFieldsChild(&b)
    try b.startTable(fieldCount: 15)
    try b.add(slot: F.i64, value: Int64.min, default: 0)
    try b.add(slot: F.u64, value: UInt64.max, default: 0)
    try b.add(slot: F.f64, value: -0.0 as Float64, default: 0)  // bitwise: kept
    try b.addOffset(slot: F.child, target: child)
    try b.addOffset(slot: F.other, target: other)
    try b.add(slot: F.i32, value: Int32.min, default: 0)
    try b.add(slot: F.u32, value: UInt32.max, default: 0)
    try b.add(slot: F.f32, value: 24.5 as Float32, default: 0)
    try b.add(slot: F.seven, value: Int32(7), default: 7)        // default: skipped
    try b.add(slot: F.i16, value: Int16.min, default: 0)
    try b.add(slot: F.u16, value: UInt16(42), default: 0)
    try b.addOptional(slot: F.maybe, value: UInt16(0))           // present zero
    try b.add(slot: F.b, value: true, default: false)
    try b.add(slot: F.i8, value: Int8.min, default: 0)
    try b.add(slot: F.u8, value: UInt8.max, default: 0)
    let root = try b.endTable(as: FieldsKind.self)
    try b.finish(root: root, identifier: fieldsID)
}

func checkFieldsChild(_ t: TableReader) throws {
    try expect(try t.int32(slot: F.i32) == 42, "child.i32 != 42")
    for slot in 0 ... F.other where slot != F.i32 {
        try expect(try t.has(slot: slot) == false, "child slot \(slot) present")
    }
}

func checkFieldsValues(_ t: TableReader) throws {
    try expect(try t.bool(slot: F.b) == true, "b")
    try expect(try t.int8(slot: F.i8) == .min, "i8")
    try expect(try t.uint8(slot: F.u8) == .max, "u8")
    try expect(try t.int16(slot: F.i16) == .min, "i16")
    try expect(try t.uint16(slot: F.u16) == 42, "u16")
    try expect(try t.int32(slot: F.i32) == .min, "i32")
    try expect(try t.uint32(slot: F.u32) == .max, "u32")
    try expect(try t.int64(slot: F.i64) == .min, "i64")
    try expect(try t.uint64(slot: F.u64) == .max, "u64")
    try expect(try t.float32(slot: F.f32).bitPattern == 0x41C4_0000, "f32 bits")
    // flatc omits −0.0 (== default 0), the Swift builder keeps its bits:
    // both read as a zero; the sign is checked through flatc's JSON.
    try expect(try t.float64(slot: F.f64) == 0, "f64 != ±0")
    try expect(try t.int32(slot: F.seven, default: 7) == 7, "seven")
    try expect(try t.optionalUInt16(slot: F.maybe) == 0, "maybe != 0")
    try checkFieldsChild(try t.requiredTable(slot: F.child))
    try checkFieldsChild(try t.requiredTable(slot: F.other))
}

func encodeFieldsEmpty(_ b: inout FlatBufferBuilder<32>) throws(FlatBufferError) {
    try b.startTable(fieldCount: 15)
    let root = try b.endTable(as: FieldsKind.self)
    try b.finish(root: root, identifier: fieldsID)
}

func checkFieldsEmpty(_ t: TableReader) throws {
    for slot in 0 ... F.other {
        try expect(try t.has(slot: slot) == false, "slot \(slot) present")
    }
    try expect(try t.int32(slot: F.seven, default: 7) == 7, "seven default")
    try expect(try t.optionalUInt16(slot: F.maybe) == nil, "maybe not null")
}

// MARK: - Evolution/ItemV1.fbs, ItemV2.fbs

func encodeItemV1(_ b: inout FlatBufferBuilder<32>) throws(FlatBufferError) {
    try b.startTable(fieldCount: 2)
    try b.add(slot: 1, value: UInt32(2), default: 0)
    try b.add(slot: 0, value: UInt16(1), default: 0)
    let root = try b.endTable(as: ItemKind.self)
    try b.finish(root: root, identifier: itemID)
}

func checkItemV1(_ t: TableReader) throws {
    try expect(try t.uint16(slot: 0) == 1 && t.uint32(slot: 1) == 2, "a, b")
    // Read with the V2 schema: new fields at their defaults.
    try expect(try t.int32(slot: 2, default: 7) == 7, "c default")
    try expect(try t.optionalUInt16(slot: 3) == nil, "d not null")
    try expect(try t.table(slot: 4) == nil, "e present")
}

func encodeItemV2(_ b: inout FlatBufferBuilder<32>) throws(FlatBufferError) {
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

func checkItemV2(_ t: TableReader) throws {
    try expect(try t.uint16(slot: 0) == 3 && t.uint32(slot: 1) == 4, "a, b")
    try expect(try t.int32(slot: 2, default: 7) == -5, "c")
    try expect(try t.optionalUInt16(slot: 3) == 0, "d != 0")
    let e = try t.requiredTable(slot: 4)
    try expect(try e.uint16(slot: 0) == 6, "e.a")
}


// MARK: - Collections.fbs

/// Slots of Integration/Schema/Collections.fbs.
enum C {
    static let name = 0, empty = 1, nul = 2, multi = 3, u8s = 4, i16s = 5
    static let u64s = 6, emptyU64s = 7, f64s = 8, bools = 9, names = 10
    static let items = 11, mixed = 12, nested = 13, wide = 14, points = 15
    static let padded = 16, wides = 17, missing = 18, missingVec = 19
}

let multiText = Array("Привет, 世界 😀".utf8)

func encodeCollections(_ b: inout FlatBufferBuilder<32>, framing: Framing) throws(FlatBufferError) {
    let name = try b.createString(Array("FlatBuffers".utf8).span)
    let empty = try b.createString([UInt8]().span)
    let nul = try b.createString([0x61, 0x00, 0x62].span)
    let multi = try b.createString(multiText.span)
    let u8s = try b.createVector([UInt8(0), 1, 127, 128, 255].span)
    let i16s = try b.createVector([Int16.min, -1, 0, 1, .max].span)
    let u64s = try b.createVector([UInt64(0), 9_007_199_254_740_993, .max].span)
    let emptyU64s = try b.createVector([UInt64]().span)
    let f64s = try b.createVector([-0.0, 1.5, -2.25].span)
    let bools = try b.createVector([true, false, true].span)
    let n0 = try b.createString(Array("alpha".utf8).span)
    let n1 = try b.createString([UInt8]().span)
    let n2 = try b.createString(Array("γ".utf8).span)
    let names = try b.createStringVector([n0, n1, n2].span)

    let oneName = try b.createString(Array("one".utf8).span)
    let threeName = try b.createString([UInt8]().span)
    var items: [Offset<CollItemKind>] = []
    for (id, text) in [(UInt32(1), Optional(oneName)), (2, nil), (3, Optional(threeName))] {
        try b.startTable(fieldCount: 2)
        try b.add(slot: 0, value: id, default: 0)
        if let text { try b.addOffset(slot: 1, target: text) }
        items.append(try b.endTable(as: CollItemKind.self))
    }
    let itemVector = try b.createTableVector(items.span)

    // Struct vectors through one reused element buffer, last element first.
    var point = try StructBuffer<12>()
    try b.startStructVector(count: 2, size: 12, alignment: 4)
    for (x, y, z) in [(Float32(-1.5), Float32(0), Float32(0.25)), (1, 2, 3)] {
        point.clear()
        try point.store(x, at: 0)
        try point.store(y, at: 4)
        try point.store(z, at: 8)
        try b.appendStruct(&point)
    }
    let points = try b.endStructVector(as: StructKind.self)
    var padded = try StructBuffer<8>()
    try b.startStructVector(count: 3, size: 8, alignment: 4)
    for (u, v) in [(UInt32(5), UInt8(6)), (3, 4), (1, 2)] {
        padded.clear()
        try padded.store(u, at: 0)
        try padded.store(v, at: 4)
        try b.appendStruct(&padded)
    }
    let paddedVector = try b.endStructVector(as: StructKind.self)
    var wide = try StructBuffer<16>()
    try b.startStructVector(count: 2, size: 16, alignment: 16)
    for (v, k) in [(UInt64(2), Int8(-2)), (1, 1)] {
        wide.clear()
        try wide.store(v, at: 0)
        try wide.store(k, at: 8)
        try b.appendStruct(&wide)
    }
    let wideVector = try b.endStructVector(as: StructKind.self)

    var mixed = try StructBuffer<12>()
    try mixed.store(UInt8.max, at: 0)
    try mixed.store(UInt32.max, at: 4)
    try mixed.store(UInt16.max, at: 8)
    var nested = try StructBuffer<20>()
    try nested.store(UInt8(1), at: 0)
    try nested.store(UInt32(2), at: 4)
    try nested.store(UInt16(3), at: 8)
    try nested.store(Int8(-1), at: 12)
    try nested.store(UInt16(10), at: 14)
    try nested.store(UInt16(20), at: 16)
    try nested.store(UInt16(30), at: 18)
    wide.clear()
    try wide.store(UInt64.max, at: 0)
    try wide.store(Int8.min, at: 8)

    try b.startTable(fieldCount: 20)
    try b.addStruct(slot: C.wide, buffer: &wide, alignment: 16)
    try b.addOffset(slot: C.name, target: name)
    try b.addOffset(slot: C.empty, target: empty)
    try b.addOffset(slot: C.nul, target: nul)
    try b.addOffset(slot: C.multi, target: multi)
    try b.addOffset(slot: C.u8s, target: u8s)
    try b.addOffset(slot: C.i16s, target: i16s)
    try b.addOffset(slot: C.u64s, target: u64s)
    try b.addOffset(slot: C.emptyU64s, target: emptyU64s)
    try b.addOffset(slot: C.f64s, target: f64s)
    try b.addOffset(slot: C.bools, target: bools)
    try b.addOffset(slot: C.names, target: names)
    try b.addOffset(slot: C.items, target: itemVector)
    try b.addOffset(slot: C.points, target: points)
    try b.addOffset(slot: C.padded, target: paddedVector)
    try b.addOffset(slot: C.wides, target: wideVector)
    try b.addStruct(slot: C.nested, buffer: &nested, alignment: 4)
    try b.addStruct(slot: C.mixed, buffer: &mixed, alignment: 4)
    let root = try b.endTable(as: CollectionsKind.self)
    try b.finish(root: root, framing: framing, identifier: collectionsID)
}

func bytes(_ view: FBStringView) -> [UInt8] {
    var out: [UInt8] = []
    for i in view.utf8.indices { out.append(view.utf8[i]) }
    return out
}

func text(_ t: TableReader, _ slot: Int) throws -> [UInt8]? {
    guard let view = try t.string(slot: slot) else { return nil }
    _ = try view.validatedUTF8()  // every string of the fixtures is UTF-8
    return bytes(view)
}

func checkCollections(_ t: TableReader) throws {
    try expect(try text(t, C.name) == Array("FlatBuffers".utf8), "name")
    try expect(try text(t, C.empty) == [], "empty")
    try expect(try text(t, C.nul) == [0x61, 0x00, 0x62], "nul")
    guard let multi = try t.string(slot: C.multi) else { throw Mismatch(description: "multi absent") }
    try expect(bytes(multi) == multiText && multi.count == 25, "multi")
    _ = try multi.validatedUTF8()
    try expect(try text(t, C.missing) == nil, "missing present")
    try expect(try t.has(slot: C.missingVec) == false, "missing_vec present")

    func values<T: FlatBufferScalar>(_: T.Type, _ slot: Int) throws -> [T] {
        guard let v = try t.vector(of: T.self, slot: slot) else { throw Mismatch(description: "vector \(slot) absent") }
        return try (0 ..< v.count).map { try v.element(at: $0) }
    }
    try expect(try values(UInt8.self, C.u8s) == [0, 1, 127, 128, 255], "u8s")
    try expect(try values(Int16.self, C.i16s) == [.min, -1, 0, 1, .max], "i16s")
    try expect(try values(UInt64.self, C.u64s) == [0, 9_007_199_254_740_993, .max], "u64s")
    try expect(try values(UInt64.self, C.emptyU64s).isEmpty, "empty_u64s")
    try expect(try values(Float64.self, C.f64s).map(\.bitPattern) == [0x8000_0000_0000_0000, 0x3FF8_0000_0000_0000, 0xC002_0000_0000_0000], "f64s bits")
    try expect(try values(Bool.self, C.bools) == [true, false, true], "bools")

    guard let names = try t.stringVector(slot: C.names) else { throw Mismatch(description: "names absent") }
    try expect(try (0 ..< names.count).map { bytes(try names.string(at: $0)) } == [Array("alpha".utf8), [], Array("γ".utf8)], "names")
    guard let items = try t.tableVector(of: CollItemKind.self, slot: C.items) else { throw Mismatch(description: "items absent") }
    try expect(items.count == 3, "items count")
    for (i, expected) in [(UInt32(1), Optional(Array("one".utf8))), (2, nil), (3, Optional([UInt8]()))].enumerated() {
        let item = try items.table(at: i)
        try expect(try item.uint32(slot: 0) == expected.0 && text(item, 1) == expected.1, "item \(i)")
    }

    guard let mixed = try t.structField(slot: C.mixed, size: 12, alignment: 4),
          let nested = try t.structField(slot: C.nested, size: 20, alignment: 4),
          let wide = try t.structField(slot: C.wide, size: 16, alignment: 16)
    else { throw Mismatch(description: "struct absent") }
    try expect(try mixed.scalar(UInt8.self, at: 0) == .max && mixed.scalar(UInt32.self, at: 4) == .max
        && mixed.scalar(UInt16.self, at: 8) == .max, "mixed")
    let m = try nested.nested(at: 0, size: 12, alignment: 4)
    try expect(try m.scalar(UInt8.self, at: 0) == 1 && m.scalar(UInt32.self, at: 4) == 2
        && m.scalar(UInt16.self, at: 8) == 3 && nested.scalar(Int8.self, at: 12) == -1, "nested")
    try expect(try (0 ..< 3).map { try nested.scalar(UInt16.self, at: 14 + 2 * $0) } == [10, 20, 30], "nested.arr")
    try expect(try wide.scalar(UInt64.self, at: 0) == .max && wide.scalar(Int8.self, at: 8) == .min, "wide")

    guard let points = try t.structVector(of: StructKind.self, slot: C.points, size: 12, alignment: 4),
          let padded = try t.structVector(of: StructKind.self, slot: C.padded, size: 8, alignment: 4),
          let wides = try t.structVector(of: StructKind.self, slot: C.wides, size: 16, alignment: 16)
    else { throw Mismatch(description: "struct vector absent") }
    let p = try (0 ..< points.count).map { i in
        let e = try points.structElement(at: i)
        return try [0, 4, 8].map { try e.scalar(Float32.self, at: $0) }
    }
    try expect(p == [[1, 2, 3], [-1.5, 0, 0.25]], "points")
    let q = try (0 ..< padded.count).map { i in
        let e = try padded.structElement(at: i)
        return [try e.scalar(UInt32.self, at: 0), UInt32(try e.scalar(UInt8.self, at: 4))]
    }
    try expect(q == [[1, 2], [3, 4], [5, 6]], "padded")
    let w = try (0 ..< wides.count).map { i in
        let e = try wides.structElement(at: i)
        return [Int64(try e.scalar(UInt64.self, at: 0)), Int64(try e.scalar(Int8.self, at: 8))]
    }
    try expect(w == [[1, 1], [2, -2]], "wides")
}

let baseCases: [Case] = [
    Case(name: "sample", framing: .plain, identifier: testID,
         encode: { b throws(FlatBufferError) in try encodeSample(&b, framing: .plain) },
         check: checkSample),
    Case(name: "sample_prefixed", framing: .sizePrefixed, identifier: testID,
         encode: { b throws(FlatBufferError) in try encodeSample(&b, framing: .sizePrefixed) },
         check: checkSample),
    Case(name: "fields_values", framing: .plain, identifier: fieldsID,
         encode: encodeFieldsValues, check: checkFieldsValues),
    Case(name: "fields_empty", framing: .plain, identifier: fieldsID,
         encode: encodeFieldsEmpty, check: checkFieldsEmpty),
    Case(name: "item_v1", framing: .plain, identifier: itemID,
         encode: encodeItemV1, check: checkItemV1),
    Case(name: "item_v2", framing: .plain, identifier: itemID,
         encode: encodeItemV2, check: checkItemV2),
    Case(name: "collections", framing: .plain, identifier: collectionsID,
         encode: { b throws(FlatBufferError) in try encodeCollections(&b, framing: .plain) },
         check: checkCollections),
    Case(name: "collections_prefixed", framing: .sizePrefixed, identifier: collectionsID,
         encode: { b throws(FlatBufferError) in try encodeCollections(&b, framing: .sizePrefixed) },
         check: checkCollections),
]

let cases = baseCases + stage5Cases

// MARK: - Commands

func encode(_ c: Case, to path: String) throws {
    var storage = [UInt8](repeating: 0, count: 4096)
    var output: [UInt8] = []
    do throws(FlatBufferError) {
        var builder = try FlatBufferBuilder<32>(storage.mutableSpan)
        try c.encode(&builder)
        let bytes = try builder.finishedBytes()
        output.reserveCapacity(bytes.count)
        for i in bytes.indices { output.append(bytes[i]) }
    } catch {
        throw Mismatch(description: "encode failed: \(error)")
    }
    try Data(output).write(to: URL(fileURLWithPath: path))
    print("encode \(c.name): \(output.count) bytes -> \(path)")
}

func check(_ c: Case, from path: String) throws {
    let input = [UInt8](try Data(contentsOf: URL(fileURLWithPath: path)))
    let span = input.span
    do {
        let root = try BufferReader(span).root(framing: c.framing, identifier: c.identifier)
        try c.check(root)
    } catch let error as FlatBufferError {
        throw Mismatch(description: "read failed: \(error)")
    }
    var verified = ""
    if let verify = c.verify {
        do throws(FlatBufferError) {
            let s = try verify(span)
            verified = ", verified: \(s.objects) objects, \(s.bytes) bytes, depth \(s.depth)"
        } catch {
            throw Mismatch(description: "verification failed: \(error)")
        }
    }
    print("check \(c.name): ok (\(input.count) bytes, \(path)\(verified))")
}

@main
struct FixtureTool {
    static func main() {
        let args = CommandLine.arguments
        if args.count == 2, args[1] == "cases" {
            for c in cases { print(c.name) }
            return
        }
        guard args.count == 4, let c = cases.first(where: { $0.name == args[2] }) else {
            FileHandle.standardError.write(Data("usage: FixtureTool encode|check <case> <file> | cases\n".utf8))
            exit(2)
        }
        do {
            switch args[1] {
            case "encode": try encode(c, to: args[3])
            case "check": try check(c, from: args[3])
            default:
                FileHandle.standardError.write(Data("unknown command \(args[1])\n".utf8))
                exit(2)
            }
        } catch {
            FileHandle.standardError.write(Data("FixtureTool \(args[1]) \(c.name): \(error)\n".utf8))
            exit(1)
        }
    }
}
