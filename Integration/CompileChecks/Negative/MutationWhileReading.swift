// EXPECT: overlapping accesses to 'storage'
// The input must stay unchanged while a reader borrows it.
import FlatBuffersCore

public func mutateWhileReading() throws(FlatBufferError) -> UInt32 {
    var storage = InlineArray<8, UInt8>(repeating: 0)
    let reader = BufferReader(storage.span)
    storage[0] = 1
    return try reader.readUInt32(at: 0)
}
