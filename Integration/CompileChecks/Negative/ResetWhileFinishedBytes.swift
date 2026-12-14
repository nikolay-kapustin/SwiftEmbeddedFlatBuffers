// EXPECT: overlapping accesses to 'builder'
// The finished frame borrows the builder: no reset while it is in use.
import FlatBuffersCore

enum Kind {}

public func resetWhileReading() throws(FlatBufferError) -> UInt8 {
    var storage = InlineArray<32, UInt8>(repeating: 0)
    var builder = try FlatBufferBuilder<1>(storage.mutableSpan)
    try builder.startTable(fieldCount: 1)
    try builder.add(slot: 0, value: UInt8(42))
    let table = try builder.endTable(as: Kind.self)
    try builder.finish(root: table)
    let bytes = try builder.finishedBytes()
    builder.reset()
    return bytes[bytes.count - 1]
}
