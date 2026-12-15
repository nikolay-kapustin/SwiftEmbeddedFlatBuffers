// EXPECT: conform to 'TableKind'
// A string is not a union member in v1 (decision Q15).
import FlatBuffersCore

enum ShapeUnion {}

public func stringMember(_ b: inout FlatBufferBuilder<2>) throws(FlatBufferError) {
    let s = try b.createString([UInt8(0x61)].span)
    _ = try UnionOffset<ShapeUnion>(tag: 1, target: s)
}
