// Writing unions: one choice value (tag + real target) written as a pair
// of slots, and union vectors as a pair of vectors (specification §4.3,
// decisions Q15 and Q15-2: v1 members are tables, NONE is never written
// inside a vector).

/// Marker of a table kind (`Offset<K>` from `endTable(as: K.self)`).
/// Required where only tables are accepted: union members (decision Q15).
/// Generated code declares `enum ReadingKind: TableKind {}`; `StringRef`
/// and `VectorRef` do not conform, so a string or vector cannot be passed.
public protocol TableKind {}

/// One chosen member of union `Union`: its tag and a finished table.
///
/// There is no NONE value: NONE is the absence of a `UnionOffset` (`nil`
/// for a single union), so a reference can never be passed by mistake for
/// it, and no `Offset` is ever made up for it. The binding pairs each tag
/// with the table kind the schema assigns to it.
@frozen
public struct UnionOffset<Union>: Sendable, BitwiseCopyable {
    /// The member tag, never `0`.
    public let tag: UInt8
    @usableFromInline let distance: UInt32

    /// A member: `tag` names the table kind of `target` in the schema.
    /// Throws `invalidUnion` for tag `0` (NONE has no target).
    @inlinable
    public init<Kind: TableKind>(tag: UInt8, target: Offset<Kind>) throws(FlatBufferError) {
        guard tag != 0 else { throw .invalidUnion }
        self.tag = tag
        self.distance = target.distance
    }
}

extension UnionOffset: Equatable {
    @inlinable
    public static func == (lhs: UnionOffset, rhs: UnionOffset) -> Bool {
        lhs.tag == rhs.tag && lhs.distance == rhs.distance
    }
}

extension UnionOffset: ReferenceTarget {
    @inlinable var targetDistance: Int { Int(truncatingIfNeeded: distance) }
}

/// The two vectors of a union vector `[U]`, created together.
@frozen
public struct UnionVectorOffset<Union>: Sendable, BitwiseCopyable {
    /// `[ubyte]` of tags.
    public let types: Offset<VectorRef<UInt8>>
    /// `[offset]` of targets.
    public let values: Offset<VectorRef<UnionRef<Union>>>

    @inlinable
    init(types: Offset<VectorRef<UInt8>>, values: Offset<VectorRef<UnionRef<Union>>>) {
        self.types = types
        self.values = values
    }
}

extension FlatBufferBuilder {
    /// Adds a union field: the value to `valueSlot` and its tag to
    /// `typeSlot`, or nothing for NONE (`value == nil`).
    ///
    /// Checks before any write: state, both slots (`invalidSlot` also when
    /// they are equal), duplicates of both, the target like `addOffset`
    /// (`invalidOffset`), and the space for both parts (`bufferTooSmall`).
    @inlinable
    @_lifetime(self: copy self)
    public mutating func addUnion<U>(
        typeSlot: Int, valueSlot: Int, value: UnionOffset<U>?
    ) throws(FlatBufferError) {
        do throws(FlatBufferError) {
            try checkSlotPair(typeSlot, valueSlot)
            guard let value else { return }
            try checkTarget(value.targetDistance)
            // The reference word, then the tag byte.
            let word = try writer.blockEnd(from: writer.used, alignment: 4, extra: 0, blockBytes: 4)
            try writer.requireCapacity(try checkedAdd(word, 1))
            try writeReference(slot: valueSlot, distance: value.targetDistance)
            try writeScalar(value.tag, slot: typeSlot)
        } catch {
            throw fail(error)
        }
    }

    /// Writes a union vector: the value vector, then the tag vector, from
    /// members finished earlier in this session. Only allowed outside a
    /// table. Every target (`invalidOffset`) and the space for both vectors
    /// (`bufferTooSmall`) are checked before the first byte.
    @inlinable
    @_lifetime(self: copy self)
    public mutating func createUnionVector<U>(
        _ members: Span<UnionOffset<U>>
    ) throws(FlatBufferError) -> UnionVectorOffset<U> {
        do throws(FlatBufferError) {
            try require(.idle)
            try checkReferences(members)
            let n = members.count
            let valueBytes = try checkedMultiply(n, 4)
            let tagBlock = try checkedAdd(n, 4)
            let valuesEnd = try writer.blockEnd(from: writer.used, alignment: 4, extra: valueBytes,
                                                blockBytes: try checkedAdd(valueBytes, 4))
            try writer.requireCapacity(try writer.blockEnd(from: valuesEnd, alignment: 4, extra: n,
                                                           blockBytes: tagBlock))
            let values = try pushReferences(members)
            try writer.prep(alignment: 4, extra: n, blockBytes: tagBlock)
            var i = n
            while i > 0 {
                i &-= 1
                try writer.push(members[i].tag)
            }
            try writer.push(UInt32(truncatingIfNeeded: n))
            return UnionVectorOffset(types: Offset(distance: writer.used),
                                     values: Offset(distance: values))
        } catch {
            throw fail(error)
        }
    }

    /// Adds a union vector created by `createUnionVector` to its two slots.
    /// Checks both slots, both targets and the space for both reference
    /// words before any write.
    @inlinable
    @_lifetime(self: copy self)
    public mutating func addUnionVector<U>(
        typeSlot: Int, valueSlot: Int, vector: UnionVectorOffset<U>
    ) throws(FlatBufferError) {
        do throws(FlatBufferError) {
            try checkSlotPair(typeSlot, valueSlot)
            try checkTarget(vector.values.position)
            try checkTarget(vector.types.position)
            // Two reference words; the second needs no padding.
            let word = try writer.blockEnd(from: writer.used, alignment: 4, extra: 0, blockBytes: 4)
            try writer.requireCapacity(try checkedAdd(word, 4))
            try writeReference(slot: valueSlot, distance: vector.values.position)
            try writeReference(slot: typeSlot, distance: vector.types.position)
        } catch {
            throw fail(error)
        }
    }

    // MARK: - Internals

    /// Both slots of a union are valid, different and not yet written.
    @inlinable
    func checkSlotPair(_ typeSlot: Int, _ valueSlot: Int) throws(FlatBufferError) {
        try checkSlot(typeSlot)
        try checkSlot(valueSlot)
        guard typeSlot != valueSlot else { throw .invalidSlot }
        try checkDuplicate(typeSlot)
        try checkDuplicate(valueSlot)
    }
}
