// Unions: a tag slot (`UInt8`) and a value slot (reference), checked as one
// pair (specification §3.4). Members of v1 unions are tables (decision Q15);
// a tag the reader does not know is returned raw, never interpreted.

/// Marker kind of the value vector of a union vector `[U]`.
public enum UnionRef<Union> {}

/// The value of a present union: its raw tag and the checked position of
/// its target. Nothing is interpreted until the binding asks for a table.
///
/// The target position lies inside the message (a forward reference of at
/// least 4 bytes, at least one byte left); its alignment and header are
/// checked only by `table()`, because an unknown tag of a newer schema may
/// name another kind of target.
public struct UnionReader: ~Escapable {
    /// The whole message. Never copied.
    public let bytes: Span<UInt8>
    /// The raw tag, never `0` (NONE is `nil` at the accessor).
    public let tag: UInt8
    /// Target position, relative to the message start.
    public let position: Int
    @usableFromInline let headerEnd: Int

    @inlinable
    @_lifetime(copy bytes)
    init(_ bytes: Span<UInt8>, tag: UInt8, position: Int, headerEnd: Int) {
        self.bytes = bytes
        self.tag = tag
        self.position = position
        self.headerEnd = headerEnd
    }

    /// The target as a table, for a tag the binding knows to name a table.
    /// Checks the table header and vtable like any child table.
    @inlinable
    @_lifetime(copy self)
    public func table() throws(FlatBufferError) -> TableReader {
        try TableReader(bytes, table: position, headerEnd: headerEnd)
    }
}

/// Target of the union reference word at `p` (4-aligned, inside `bytes`):
/// `0` is a missing target (`invalidUnion`), `1…3` `invalidOffset`, past
/// the end `outOfBounds`; the target must leave at least one byte.
@inlinable
func unionTarget(in bytes: Span<UInt8>, word p: Int) throws(FlatBufferError) -> Int {
    let u = loadLittleEndian(UInt32.self, from: bytes, at: p)
    guard u != 0 else { throw .invalidUnion }
    let target = try forwardTarget(in: bytes, word: p)
    guard target < bytes.count else { throw .outOfBounds }
    return target
}

extension TableReader {
    /// The union stored in `typeSlot` (tag) and `valueSlot` (reference), or
    /// `nil` for NONE (tag absent or `0`, value absent).
    ///
    /// Errors: `invalidUnion` for a value without a tag, a tag without a
    /// value, or a zero value word; the usual field and reference errors
    /// otherwise. The tag is returned raw: a strict binding maps unknown
    /// tags to `unknownUnionTag`.
    @inlinable
    @_lifetime(copy self)
    public func union(typeSlot: Int, valueSlot: Int) throws(FlatBufferError) -> UnionReader? {
        let tag = try uint8(slot: typeSlot)
        guard let p = try fieldPosition(slot: valueSlot, width: 4, alignment: 4) else {
            guard tag == 0 else { throw .invalidUnion }
            return nil
        }
        guard tag != 0 else { throw .invalidUnion }
        return UnionReader(bytes, tag: tag, position: try unionTarget(in: bytes, word: p),
                           headerEnd: headerEnd)
    }

    /// Like `union`, but NONE is `missingRequiredField` (a `required` union).
    @inlinable
    @_lifetime(copy self)
    public func requiredUnion(typeSlot: Int, valueSlot: Int) throws(FlatBufferError) -> UnionReader {
        guard let value = try union(typeSlot: typeSlot, valueSlot: valueSlot) else {
            throw .missingRequiredField
        }
        return value
    }

    /// The union vector stored in `typeSlot` (`[ubyte]` of tags) and
    /// `valueSlot` (`[offset]`), or `nil` when both are absent.
    ///
    /// Errors: `invalidUnion` when only one of the two vectors is present
    /// or their counts differ; the usual vector errors otherwise. Elements
    /// are checked on access.
    @inlinable
    @_lifetime(copy self)
    public func unionVector(typeSlot: Int, valueSlot: Int) throws(FlatBufferError) -> UnionVectorReader? {
        let tagsAt = try referenceTarget(slot: typeSlot)
        let valuesAt = try referenceTarget(slot: valueSlot)
        guard let tq = tagsAt, let vq = valuesAt else {
            guard tagsAt == nil, valuesAt == nil else { throw .invalidUnion }
            return nil
        }
        let tags = try VectorReader<UInt8>(bytes, at: tq, stride: 1, alignment: 1, headerEnd: headerEnd)
        let values = try VectorReader<UInt32>(bytes, at: vq, stride: 4, alignment: 4, headerEnd: headerEnd)
        guard tags.count == values.count else { throw .invalidUnion }
        return UnionVectorReader(bytes, tags: tags.start, values: values.start,
                                 count: tags.count, headerEnd: headerEnd)
    }
}

/// A union vector: the tag and value vectors, already checked to have the
/// same count. Elements are checked on each access.
public struct UnionVectorReader: ~Escapable {
    /// The whole message. Never copied.
    public let bytes: Span<UInt8>
    /// Data start of the tag vector.
    public let tagsStart: Int
    /// Data start of the value vector.
    public let valuesStart: Int
    /// Number of elements of both vectors.
    public let count: Int
    @usableFromInline let headerEnd: Int

    @inlinable
    @_lifetime(copy bytes)
    init(_ bytes: Span<UInt8>, tags: Int, values: Int, count: Int, headerEnd: Int) {
        self.bytes = bytes
        self.tagsStart = tags
        self.valuesStart = values
        self.count = count
        self.headerEnd = headerEnd
    }

    @inlinable public var isEmpty: Bool { count == 0 }

    /// The raw tag of element `index` (`0` is NONE).
    @inlinable
    public func tag(at index: Int) throws(FlatBufferError) -> UInt8 {
        guard index >= 0, index < count else { throw .indexOutOfRange }
        return bytes[tagsStart &+ index]
    }

    /// Element `index`, or `nil` for NONE.
    ///
    /// Errors: `indexOutOfRange`; `invalidUnion` for NONE with a non-zero
    /// word or a non-zero tag with a zero word; reference errors otherwise.
    @inlinable
    @_lifetime(copy self)
    public func element(at index: Int) throws(FlatBufferError) -> UnionReader? {
        let tag = try tag(at: index)
        let p = valuesStart &+ (index &<< 2)
        if tag == 0 {
            guard loadLittleEndian(UInt32.self, from: bytes, at: p) == 0 else { throw .invalidUnion }
            return nil
        }
        return UnionReader(bytes, tag: tag, position: try unionTarget(in: bytes, word: p),
                           headerEnd: headerEnd)
    }
}
