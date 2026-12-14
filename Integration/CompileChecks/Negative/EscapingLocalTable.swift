// EXPECT: lifetime-dependent value escapes its scope
// A table read from local storage must not outlive that storage.
import FlatBuffersCore

@_lifetime(copy bytes)
public func leakTable(_ bytes: Span<UInt8>) throws(FlatBufferError) -> TableReader {
    let local = InlineArray<16, UInt8>(repeating: 0)
    return try BufferReader(local.span).root()
}
