// EXPECT: lifetime-dependent value escapes its scope
// A reader over local storage must not outlive that storage.
import FlatBuffersCore

@_lifetime(copy bytes)
public func leak(_ bytes: Span<UInt8>) -> BufferReader {
    let local = InlineArray<8, UInt8>(repeating: 0)
    return BufferReader(local.span)
}
