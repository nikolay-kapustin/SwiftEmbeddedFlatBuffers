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

let testID = FileIdentifier(0x54, 0x45, 0x53, 0x54)   // "TEST"
let fieldsID = FileIdentifier(0x46, 0x4C, 0x44, 0x53) // "FLDS"
let itemID = FileIdentifier(0x49, 0x54, 0x45, 0x4D)   // "ITEM"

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
    let encode: @Sendable (inout FlatBufferBuilder<15>) throws(FlatBufferError) -> Void
    let check: @Sendable (TableReader) throws -> Void
}

// MARK: - Sample.fbs

func encodeSample(_ b: inout FlatBufferBuilder<15>, framing: Framing) throws(FlatBufferError) {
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

func encodeFieldsChild(_ b: inout FlatBufferBuilder<15>) throws(FlatBufferError) -> Offset<FieldsKind> {
    try b.startTable(fieldCount: 15)
    try b.add(slot: F.i32, value: Int32(42), default: 0)
    return try b.endTable(as: FieldsKind.self)
}

func encodeFieldsValues(_ b: inout FlatBufferBuilder<15>) throws(FlatBufferError) {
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

func encodeFieldsEmpty(_ b: inout FlatBufferBuilder<15>) throws(FlatBufferError) {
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

func encodeItemV1(_ b: inout FlatBufferBuilder<15>) throws(FlatBufferError) {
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

func encodeItemV2(_ b: inout FlatBufferBuilder<15>) throws(FlatBufferError) {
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

let cases: [Case] = [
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
]

// MARK: - Commands

func encode(_ c: Case, to path: String) throws {
    var storage = [UInt8](repeating: 0, count: 1024)
    var output: [UInt8] = []
    do throws(FlatBufferError) {
        var builder = try FlatBufferBuilder<15>(storage.mutableSpan)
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
    print("check \(c.name): ok (\(input.count) bytes, \(path))")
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
