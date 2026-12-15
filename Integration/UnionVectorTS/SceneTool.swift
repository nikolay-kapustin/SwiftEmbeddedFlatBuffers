// Union vector exchange, Swift side: UnionVector.fbs through the public API
// of FlatBuffersCore, as a separate module.
//
//   SceneTool read FILE.bin        -> canonical JSON, or {"error": "<code>"}
//   SceneTool write CASE FILE.bin  -> builds a case (empty, mixed, absent)
//
// `read` also runs the full verifier and reports a disagreement between it
// and the typed reading as an error. NONE inside a vector is readable but
// never written (decision Q15-2), so there is no `none_middle` to write.

import FlatBuffersCore
import Foundation

enum SceneKind: TableKind {}
enum PointKind: TableKind {}
enum LabelKind: TableKind {}
enum ShapeUnion {}
let sceneID = FileIdentifier(0x55, 0x56, 0x45, 0x43)  // "UVEC"

/// UnionVector.fbs: 0 Scene, 1 Point, 2 Label; union 0 Shape.
enum SceneSchema: VerificationSchema {
    static func field(of type: Int, at index: Int) -> FieldRule? {
        switch (type, index) {
        case (0, 0): return .unionVector(typeSlot: 0, valueSlot: 1, union: 0)
        case (0, 1): return .union(typeSlot: 2, valueSlot: 3, union: 0)
        case (0, 2): return .scalar(slot: 4, width: 4)
        case (1, 0), (1, 1): return .scalar(slot: index, width: 4)
        case (2, 0): return .string(slot: 0)
        default: return nil
        }
    }

    static func unionMember(of union: Int, tag: UInt8) -> Int? {
        tag == 1 || tag == 2 ? Int(tag) : nil
    }
}

// MARK: - Reading

func shape(_ u: borrowing UnionReader) throws(FlatBufferError) -> [String: Any] {
    switch u.tag {
    case 1:
        let t = try u.table()
        return ["type": "Point", "x": Int(try t.int32(slot: 0)), "y": Int(try t.int32(slot: 1))]
    case 2:
        let t = try u.table()
        var text: [UInt8] = []
        if let s = try t.string(slot: 0) {
            let v = try s.validatedUTF8()
            for i in v.indices { text.append(v[i]) }
        }
        return ["type": "Label", "text": String(decoding: text, as: UTF8.self)]
    default: throw .unknownUnionTag
    }
}

func scene(_ bytes: [UInt8]) throws(FlatBufferError) -> [String: Any] {
    let root = try BufferReader(bytes.span).root(identifier: sceneID)
    var shapes: [Any] = []
    if let vector = try root.unionVector(typeSlot: 0, valueSlot: 1) {
        for i in 0 ..< vector.count {
            if let u = try vector.element(at: i) {
                shapes.append(try shape(u))
            } else {
                shapes.append(["type": "NONE"])
            }
        }
    }
    var single: Any = NSNull()
    if let u = try root.union(typeSlot: 2, valueSlot: 3) { single = try shape(u) }
    return ["id": Int(try root.uint32(slot: 4)), "typesLength": shapes.count,
            "valuesLength": shapes.count, "shapes": shapes, "single": single]
}

func read(_ bytes: [UInt8]) -> [String: Any] {
    var verifierError: FlatBufferError?
    do throws(FlatBufferError) {
        _ = try FlatBufferVerifier<SceneSchema, 4>.verifyRoot(
            bytes.span, rootType: 0, identifier: sceneID,
            limits: VerificationLimits(maxDepth: 4, maxObjects: 64, maxBytes: 4096))
    } catch {
        verifierError = error
    }
    do throws(FlatBufferError) {
        let model = try scene(bytes)
        if let verifierError { return ["error": "verifier only: \(verifierError)"] }
        return model
    } catch {
        return ["error": verifierError == error ? "\(error)" : "reader only: \(error)"]
    }
}

// MARK: - Writing

typealias Builder = FlatBufferBuilder<5>

func point(_ b: inout Builder, _ x: Int32, _ y: Int32) throws(FlatBufferError) -> UnionOffset<ShapeUnion> {
    try b.startTable(fieldCount: 2)
    try b.add(slot: 0, value: x, default: 0)
    try b.add(slot: 1, value: y, default: 0)
    return try UnionOffset(tag: 1, target: try b.endTable(as: PointKind.self))
}

func label(_ b: inout Builder, _ text: String) throws(FlatBufferError) -> UnionOffset<ShapeUnion> {
    let s = try b.createString(Array(text.utf8).span)
    try b.startTable(fieldCount: 1)
    try b.addOffset(slot: 0, target: s)
    return try UnionOffset(tag: 2, target: try b.endTable(as: LabelKind.self))
}

func finishScene(
    _ b: inout Builder, id: UInt32, shapes: [UnionOffset<ShapeUnion>]?, single: UnionOffset<ShapeUnion>? = nil
) throws(FlatBufferError) {
    var vector: UnionVectorOffset<ShapeUnion>?
    if let shapes { vector = try b.createUnionVector(shapes.span) }
    try b.startTable(fieldCount: 5)
    if let vector { try b.addUnionVector(typeSlot: 0, valueSlot: 1, vector: vector) }
    try b.addUnion(typeSlot: 2, valueSlot: 3, value: single)
    try b.add(slot: 4, value: id, default: 0)
    try b.finish(root: try b.endTable(as: SceneKind.self), identifier: sceneID)
}

func build(_ name: String) throws -> [UInt8] {
    var storage = [UInt8](repeating: 0, count: 512)
    var out: [UInt8] = []
    do {
        var b = try Builder(storage.mutableSpan)
        switch name {
        case "empty": try finishScene(&b, id: 1, shapes: [])
        case "mixed":
            let shapes = [try point(&b, 1, -2), try label(&b, "alpha"),
                          try point(&b, .max, .min), try label(&b, "")]
            try finishScene(&b, id: 2, shapes: shapes, single: try label(&b, "one"))
        case "absent": try finishScene(&b, id: 5, shapes: nil)
        default: throw CocoaError(.featureUnsupported)
        }
        let bytes = try b.finishedBytes()
        for i in bytes.indices { out.append(bytes[i]) }
    }
    return out
}

@main
struct SceneTool {
    static func main() throws {
        let args = CommandLine.arguments
        switch (args.count > 1 ? args[1] : "", args.count) {
        case ("read", 3):
            let bytes = Array(try Data(contentsOf: URL(fileURLWithPath: args[2])))
            let json = try JSONSerialization.data(withJSONObject: read(bytes), options: [.sortedKeys])
            print(String(decoding: json, as: UTF8.self))
        case ("write", 4):
            try Data(try build(args[2])).write(to: URL(fileURLWithPath: args[3]))
        default:
            print("usage: SceneTool read FILE | write CASE FILE")
            exit(2)
        }
    }
}
