// EXPECT: lifetime-dependent value escapes its scope
// The finished frame cannot outlive a builder over local storage.
import FlatBuffersCore

enum Kind {}

@_lifetime(immortal)
public func leakFrame() throws(FlatBufferError) -> Span<UInt8> {
    var storage = InlineArray<32, UInt8>(repeating: 0)
    var builder = try FlatBufferBuilder<1>(storage.mutableSpan)
    try builder.startTable(fieldCount: 0)
    let table = try builder.endTable(as: Kind.self)
    try builder.finish(root: table)
    return try builder.finishedBytes()
}
