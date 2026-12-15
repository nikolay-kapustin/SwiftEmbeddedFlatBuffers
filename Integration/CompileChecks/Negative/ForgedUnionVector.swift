// EXPECT: initializer is inaccessible due to 'internal' protection level
// A union vector pair only comes from createUnionVector.
import FlatBuffersCore

enum ShapeUnion {}

public func forged(_ b: inout FlatBufferBuilder<2>) throws(FlatBufferError) {
    let tags = try b.createVector([UInt8(1)].span)
    let values = try b.createVector([UInt32(4)].span)
    _ = UnionVectorOffset<ShapeUnion>(types: tags, values: values)
}
