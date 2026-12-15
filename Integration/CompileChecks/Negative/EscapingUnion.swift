// EXPECT: lifetime-dependent value escapes its scope
// A union value cannot outlive the message it was read from.
import FlatBuffersCore

@_lifetime(immortal)
public func leakUnion() throws(FlatBufferError) -> UnionReader? {
    let local: [UInt8] = [12, 0, 0, 0, 0, 0, 6, 0, 4, 0, 0, 0, 6, 0, 0, 0]
    let root = try BufferReader(local.span).root()
    return try root.union(typeSlot: 0, valueSlot: 1)
}
