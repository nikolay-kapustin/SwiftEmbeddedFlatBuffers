/// Every failure of the core. No associated values and no text, so throwing
/// never allocates. Raw values are a stable external ABI (Wasm status codes):
/// they are fixed explicitly and do not depend on declaration order.
/// Code 0 is reserved for success at the ABI boundary.
public enum FlatBufferError: UInt8, Error, Sendable, BitwiseCopyable {
    /// A range does not fit the buffer.
    case outOfBounds = 1
    /// An intermediate value lost precision or overflowed.
    case arithmeticOverflow = 2
    /// A reference is zero, points backwards, or misses its target.
    case invalidOffset = 3
    /// A position violates the logical layout alignment.
    case invalidAlignment = 4
    /// The size prefix disagrees with the frame length.
    case invalidSizePrefix = 5
    /// The four identifier bytes differ from the expected ones.
    case invalidFileIdentifier = 6
    /// A vtable header or slot is malformed.
    case invalidVTable = 7
    /// A `required` field is absent.
    case missingRequiredField = 8
    /// A string lacks its NUL terminator.
    case missingTerminator = 9
    /// A string is not well-formed UTF-8.
    case invalidUTF8 = 10
    /// Union tag and value disagree.
    case invalidUnion = 11
    /// Strict decoding met a union tag unknown to the schema.
    case unknownUnionTag = 12
    /// A vector index is outside `0..<count`.
    case indexOutOfRange = 13
    /// Depth, object or byte budget of verification is exhausted.
    case verificationLimit = 14
    /// The output storage cannot hold the next block.
    case bufferTooSmall = 15
    /// A table needs more slots than the builder capacity `N`.
    case vtableCapacityExceeded = 16
    /// An object or vtable size does not fit `UInt16`.
    case objectTooLarge = 17
    /// The operation is not allowed in the current builder state.
    case invalidState = 18
    /// A field ID is outside the declared table.
    case invalidSlot = 19
    /// A field was written twice in one table.
    case duplicateSlot = 20
}
