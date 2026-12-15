// Unions and verification from a client module (public API only).
import FlatBuffersCore

enum ShapeChoice {}
enum PointTable: TableKind {}
enum SceneTable: TableKind {}

enum SceneRules: VerificationSchema {
    static func field(of type: Int, at index: Int) -> FieldRule? {
        switch (type, index) {
        case (0, 0): return .unionVector(typeSlot: 0, valueSlot: 1, union: 0)
        case (0, 1): return .union(typeSlot: 2, valueSlot: 3, union: 0, required: true)
        case (1, 0): return .scalar(slot: 0, width: 4)
        default: return nil
        }
    }
    static func unionMember(of union: Int, tag: UInt8) -> Int? { tag == 1 ? 1 : nil }
}

public func writeAndVerify(_ storage: inout InlineArray<256, UInt8>) throws(FlatBufferError) -> Int {
    var b = try FlatBufferBuilder<4>(storage.mutableSpan)
    try b.startTable(fieldCount: 1)
    try b.add(slot: 0, value: UInt32(5), default: 0)
    let point = try UnionOffset<ShapeChoice>(tag: 1, target: try b.endTable(as: PointTable.self))
    let list = try b.createUnionVector(InlineArray<2, UnionOffset<ShapeChoice>>(repeating: point).span)
    try b.startTable(fieldCount: 4)
    try b.addUnionVector(typeSlot: 0, valueSlot: 1, vector: list)
    try b.addUnion(typeSlot: 2, valueSlot: 3, value: point)
    try b.finish(root: try b.endTable(as: SceneTable.self))
    let bytes = try b.finishedBytes()
    let summary = try FlatBufferVerifier<SceneRules, 4>.verifyRoot(
        bytes, rootType: 0, limits: VerificationLimits(maxDepth: 4, maxObjects: 16, maxBytes: 256))
    let root = try BufferReader(bytes).root()
    guard let shape = try root.union(typeSlot: 2, valueSlot: 3), shape.tag == 1 else { return -1 }
    let x = try shape.table().uint32(slot: 0)
    guard let shapes = try root.unionVector(typeSlot: 0, valueSlot: 1) else { return -1 }
    return Int(x) + shapes.count + summary.objects
}
