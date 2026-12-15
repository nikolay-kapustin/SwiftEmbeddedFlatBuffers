// EXPECT: cannot convert value of type 'UnionOffset<OtherUnion>?' to expected argument type 'UnionOffset<ShapeUnion>?'
// A generated `add` accepts only its own union's choices.
import FlatBuffersCore

enum ShapeUnion {}
enum OtherUnion {}
enum PointKind: TableKind {}

func addShape(_ b: inout FlatBufferBuilder<4>, _ v: UnionOffset<ShapeUnion>?) throws(FlatBufferError) {
    try b.addUnion(typeSlot: 0, valueSlot: 1, value: v)
}

public func wrongMarker(_ b: inout FlatBufferBuilder<4>) throws(FlatBufferError) {
    try b.startTable(fieldCount: 0)
    let p = try b.endTable(as: PointKind.self)
    let other: UnionOffset<OtherUnion>? = try UnionOffset(tag: 1, target: p)
    try b.startTable(fieldCount: 2)
    try addShape(&b, other)
}
