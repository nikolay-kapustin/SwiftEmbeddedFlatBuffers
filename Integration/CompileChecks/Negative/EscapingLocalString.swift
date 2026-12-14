// EXPECT: lifetime-dependent value escapes its scope
// A string view cannot outlive the local buffer it was read from.
import FlatBuffersCore

@_lifetime(immortal)
public func leakString() throws(FlatBufferError) -> FBStringView {
    var storage = InlineArray<32, UInt8>(repeating: 0)
    storage[0] = 1
    let reader = BufferReader(storage.span)
    return try reader.root().requiredString(slot: 0)
}
