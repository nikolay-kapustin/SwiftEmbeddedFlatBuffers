// EXPECT: conform to 'TableKind'
// A vector is never a union member.
import FlatBuffersCore

enum ShapeUnion {}

public func vectorMember(_ b: inout FlatBufferBuilder<2>) throws(FlatBufferError) {
    let v = try b.createVector([UInt32(1)].span)
    _ = try UnionOffset<ShapeUnion>(tag: 1, target: v)
}
