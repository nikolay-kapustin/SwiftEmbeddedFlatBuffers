// Inline structs (specification §2.2): fixed size, schema-defined offsets,
// no vtable, stored inside a table or a vector.

/// Marker kind of a vector of structs: `Offset<VectorRef<StructRef<K>>>`
/// and `VectorReader<StructRef<K>>`, where `K` is the generated struct kind.
public enum StructRef<Kind> {}

/// A borrowed inline struct: exactly `size` bytes of the message, whose
/// start is aligned to the struct alignment. Field offsets come from the
/// schema; every access checks its range and its alignment relative to
/// the struct start.
public struct StructView: ~Escapable {
    /// The struct bytes, padding included. Never copied.
    public let bytes: Span<UInt8>

    @inlinable
    @_lifetime(copy bytes)
    init(bytes: Span<UInt8>) {
        self.bytes = bytes
    }

    /// Struct size in bytes, trailing padding included.
    @inlinable public var size: Int { bytes.count }

    /// Scalar field at byte `offset` of the struct.
    /// Errors: `outOfBounds` when the field crosses the struct end,
    /// `invalidAlignment` when `offset` is not a multiple of the width.
    // @inline(__always): metatype parameter, see "Metatype parameters" in VectorReader.swift.
    @inlinable @inline(__always)
    public func scalar<T: FlatBufferScalar>(
        _: T.Type, at offset: Int
    ) throws(FlatBufferError) -> T {
        _ = try checkedEnd(at: offset, width: T.byteWidth, limit: bytes.count)
        try checkAlignment(offset, T.byteWidth)
        return loadLittleEndian(T.self, from: bytes, at: offset)
    }

    /// Nested struct (or a fixed-size array region) of `size` bytes at
    /// byte `offset`, aligned to `alignment` within this struct.
    @inlinable
    @_lifetime(copy self)
    public func nested(
        at offset: Int, size: Int, alignment: Int
    ) throws(FlatBufferError) -> StructView {
        try checkStructLayout(size: size, alignment: alignment)
        let end = try checkedEnd(at: offset, width: size, limit: bytes.count)
        try checkAlignment(offset, alignment)
        return StructView(bytes: bytes.extracting(offset ..< end))
    }
}

extension TableReader {
    /// Inline struct field of `size` bytes and `alignment`, or `nil` when
    /// absent. The struct must lie inside the table object
    /// (`invalidVTable`) and start aligned relative to the message
    /// (`invalidAlignment`). Layout constants: see `checkStructLayout`.
    @inlinable
    @_lifetime(copy self)
    public func structField(
        slot: Int, size: Int, alignment: Int
    ) throws(FlatBufferError) -> StructView? {
        try checkStructLayout(size: size, alignment: alignment)
        guard let p = try fieldPosition(slot: slot, width: size, alignment: alignment) else {
            return nil
        }
        return StructView(bytes: bytes.extracting(p ..< p &+ size))
    }
}
