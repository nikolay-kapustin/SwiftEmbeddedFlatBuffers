// Table header and vtable resolution (specification §3.3, steps 3–4) and
// the public field accessors.

/// A borrowed view of one table whose header and vtable have been checked.
///
/// Holds the source span and the validated table start `T`, vtable start
/// `V`, vtable length and object length. Fields are located and checked on
/// each access; a corrupted field never traps and always throws.
public struct TableReader: ~Escapable {
    /// The whole message the table lives in. Never copied.
    public let bytes: Span<UInt8>
    /// Table start `T`, relative to the message start.
    public let position: Int
    /// vtable start `V = T − soffset`.
    public let vtablePosition: Int
    /// vtable length in bytes, even and `≥ 4`.
    public let vtableLength: Int
    /// Object length in bytes, `≥ 4`, including the soffset word.
    public let objectLength: Int
    /// First index after the root header (prefix, root offset, identifier).
    /// Nothing referenced from a table may start before it.
    @usableFromInline let headerEnd: Int

    /// Validates the table at `table` (already known to lie inside the
    /// frame, at or after `headerEnd`).
    ///
    /// Errors, in check order (a range error always precedes an alignment
    /// error at the same position): `outOfBounds` (soffset word),
    /// `invalidAlignment` (T), `invalidVTable` (s == 0), `outOfBounds` (V
    /// outside the message), `invalidOffset` (V inside the header),
    /// `outOfBounds` (vtable header), `invalidAlignment` (V),
    /// `invalidVTable` (vtable or object length), `outOfBounds` (vtable or
    /// object beyond the message), `invalidVTable` (vtable overlaps object).
    @inlinable
    @_lifetime(copy bytes)
    init(_ bytes: Span<UInt8>, table t: Int, headerEnd: Int) throws(FlatBufferError) {
        let length = bytes.count
        _ = try checkedEnd(at: t, width: 4, limit: length)
        try checkAlignment(t, 4)
        let s = loadLittleEndian(Int32.self, from: bytes, at: t)
        guard s != 0 else { throw .invalidVTable }

        // V = T − s on both sides of the table, without ever forming a
        // value outside 0 ... length (s may be Int32.min).
        let v: Int
        if s > 0 {
            let back = Int(truncatingIfNeeded: s)
            guard back <= t else { throw .outOfBounds }
            v = t &- back
        } else {
            // −s ≤ length − t  ⇔  s ≥ t − length; both sides fit in 32 bits.
            let room = t &- length // in −(2³¹ − 1) ... 0
            guard Int(truncatingIfNeeded: s) >= room else { throw .outOfBounds }
            v = t &- Int(truncatingIfNeeded: s)
        }
        guard v >= headerEnd else { throw .invalidOffset }
        _ = try checkedEnd(at: v, width: 4, limit: length)
        try checkAlignment(v, 2)

        let vBytes = Int(truncatingIfNeeded: loadLittleEndian(UInt16.self, from: bytes, at: v))
        let oBytes = Int(truncatingIfNeeded: loadLittleEndian(UInt16.self, from: bytes, at: v &+ 2))
        guard vBytes >= 4, vBytes & 1 == 0, oBytes >= 4 else { throw .invalidVTable }
        let vEnd = try checkedEnd(at: v, width: vBytes, limit: length)
        let tEnd = try checkedEnd(at: t, width: oBytes, limit: length)
        // The two ranges may sit in either order but may not intersect.
        guard vEnd <= t || tEnd <= v else { throw .invalidVTable }

        self.bytes = bytes
        self.position = t
        self.vtablePosition = v
        self.vtableLength = vBytes
        self.objectLength = oBytes
        self.headerEnd = headerEnd
    }

    /// Number of slots the vtable describes; higher slots are absent.
    @inlinable
    public var slotCount: Int { (vtableLength &- 4) &>> 1 }
}

// MARK: - Presence and scalars

extension TableReader {
    /// True when the vtable stores a non-zero offset for `slot`.
    /// Throws `invalidSlot` for a slot outside `0 ..< 32765` and
    /// `invalidVTable` for an offset outside the object.
    @inlinable
    public func has(slot: Int) throws(FlatBufferError) -> Bool {
        try fieldOffset(slot: slot) != nil
    }

    /// Scalar field with the schema default returned when the field is absent.
    // @inline(__always): metatype parameter, see "Metatype parameters" in VectorReader.swift.
    @inlinable @inline(__always)
    public func scalar<T: FlatBufferScalar>(
        _: T.Type, slot: Int, default value: T
    ) throws(FlatBufferError) -> T {
        guard let p = try fieldPosition(slot: slot, width: T.byteWidth, alignment: T.byteWidth)
        else { return value }
        return loadLittleEndian(T.self, from: bytes, at: p)
    }

    /// Optional scalar field (`= null` in the schema): `nil` when absent,
    /// an explicitly written zero stays a value.
    // @inline(__always): metatype parameter, see "Metatype parameters" in VectorReader.swift.
    @inlinable @inline(__always)
    public func optionalScalar<T: FlatBufferScalar>(
        _: T.Type, slot: Int
    ) throws(FlatBufferError) -> T? {
        guard let p = try fieldPosition(slot: slot, width: T.byteWidth, alignment: T.byteWidth)
        else { return nil }
        return loadLittleEndian(T.self, from: bytes, at: p)
    }
}

// MARK: - References

extension TableReader {
    /// Child table stored by reference, or `nil` when the field is absent.
    @inlinable
    @_lifetime(copy self)
    public func table(slot: Int) throws(FlatBufferError) -> TableReader? {
        guard let target = try referenceTarget(slot: slot) else { return nil }
        return try TableReader(bytes, table: target, headerEnd: headerEnd)
    }

    /// Child table of a `required` field: `missingRequiredField` when absent.
    @inlinable
    @_lifetime(copy self)
    public func requiredTable(slot: Int) throws(FlatBufferError) -> TableReader {
        guard let target = try referenceTarget(slot: slot) else {
            throw .missingRequiredField
        }
        return try TableReader(bytes, table: target, headerEnd: headerEnd)
    }
}

// MARK: - Concrete scalar accessors

extension TableReader {
    @inlinable public func bool(slot: Int, default value: Bool = false) throws(FlatBufferError) -> Bool {
        try scalar(Bool.self, slot: slot, default: value)
    }
    @inlinable public func int8(slot: Int, default value: Int8 = 0) throws(FlatBufferError) -> Int8 {
        try scalar(Int8.self, slot: slot, default: value)
    }
    @inlinable public func uint8(slot: Int, default value: UInt8 = 0) throws(FlatBufferError) -> UInt8 {
        try scalar(UInt8.self, slot: slot, default: value)
    }
    @inlinable public func int16(slot: Int, default value: Int16 = 0) throws(FlatBufferError) -> Int16 {
        try scalar(Int16.self, slot: slot, default: value)
    }
    @inlinable public func uint16(slot: Int, default value: UInt16 = 0) throws(FlatBufferError) -> UInt16 {
        try scalar(UInt16.self, slot: slot, default: value)
    }
    @inlinable public func int32(slot: Int, default value: Int32 = 0) throws(FlatBufferError) -> Int32 {
        try scalar(Int32.self, slot: slot, default: value)
    }
    @inlinable public func uint32(slot: Int, default value: UInt32 = 0) throws(FlatBufferError) -> UInt32 {
        try scalar(UInt32.self, slot: slot, default: value)
    }
    @inlinable public func int64(slot: Int, default value: Int64 = 0) throws(FlatBufferError) -> Int64 {
        try scalar(Int64.self, slot: slot, default: value)
    }
    @inlinable public func uint64(slot: Int, default value: UInt64 = 0) throws(FlatBufferError) -> UInt64 {
        try scalar(UInt64.self, slot: slot, default: value)
    }
    @inlinable public func float32(slot: Int, default value: Float32 = 0) throws(FlatBufferError) -> Float32 {
        try scalar(Float32.self, slot: slot, default: value)
    }
    @inlinable public func float64(slot: Int, default value: Float64 = 0) throws(FlatBufferError) -> Float64 {
        try scalar(Float64.self, slot: slot, default: value)
    }

    @inlinable public func optionalBool(slot: Int) throws(FlatBufferError) -> Bool? {
        try optionalScalar(Bool.self, slot: slot)
    }
    @inlinable public func optionalInt8(slot: Int) throws(FlatBufferError) -> Int8? {
        try optionalScalar(Int8.self, slot: slot)
    }
    @inlinable public func optionalUInt8(slot: Int) throws(FlatBufferError) -> UInt8? {
        try optionalScalar(UInt8.self, slot: slot)
    }
    @inlinable public func optionalInt16(slot: Int) throws(FlatBufferError) -> Int16? {
        try optionalScalar(Int16.self, slot: slot)
    }
    @inlinable public func optionalUInt16(slot: Int) throws(FlatBufferError) -> UInt16? {
        try optionalScalar(UInt16.self, slot: slot)
    }
    @inlinable public func optionalInt32(slot: Int) throws(FlatBufferError) -> Int32? {
        try optionalScalar(Int32.self, slot: slot)
    }
    @inlinable public func optionalUInt32(slot: Int) throws(FlatBufferError) -> UInt32? {
        try optionalScalar(UInt32.self, slot: slot)
    }
    @inlinable public func optionalInt64(slot: Int) throws(FlatBufferError) -> Int64? {
        try optionalScalar(Int64.self, slot: slot)
    }
    @inlinable public func optionalUInt64(slot: Int) throws(FlatBufferError) -> UInt64? {
        try optionalScalar(UInt64.self, slot: slot)
    }
    @inlinable public func optionalFloat32(slot: Int) throws(FlatBufferError) -> Float32? {
        try optionalScalar(Float32.self, slot: slot)
    }
    @inlinable public func optionalFloat64(slot: Int) throws(FlatBufferError) -> Float64? {
        try optionalScalar(Float64.self, slot: slot)
    }
}
