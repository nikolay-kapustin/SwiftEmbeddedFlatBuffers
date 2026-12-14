// EXPECT: overlapping accesses to 'storage'
// The input must stay unchanged while a table derived from it is in use.
import FlatBuffersCore

public func mutateWhileTableRead() throws(FlatBufferError) -> UInt16 {
    var storage = InlineArray<32, UInt8>(repeating: 0)
    let root = try BufferReader(storage.span).root()
    let child = try root.table(slot: 0)
    storage[0] = 1
    return try child?.uint16(slot: 0) ?? 0
}
