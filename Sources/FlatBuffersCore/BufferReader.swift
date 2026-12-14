/// A borrowed, bounds-checked view of a whole message.
///
/// Indices are relative to the first byte of the span (`B` in the
/// specification, including a size prefix when present). The physical
/// address of that byte may have any alignment.
public struct BufferReader: ~Escapable {
    /// The borrowed message bytes. Never copied.
    public let bytes: Span<UInt8>

    @inlinable
    @_lifetime(copy bytes)
    public init(_ bytes: Span<UInt8>) {
        self.bytes = bytes
    }

    /// Length `L` of the borrowed range.
    @inlinable
    public var count: Int { bytes.count }

    /// Reads a little-endian scalar at `index` after a full range check.
    /// No alignment is required: alignment rules belong to the format
    /// layer (`invalidAlignment` is reported there, not here).
    // @inline(__always): metatype parameter, see "Metatype parameters" in VectorReader.swift.
    @inlinable @inline(__always)
    public func read<T: FlatBufferScalar>(
        _: T.Type, at index: Int
    ) throws(FlatBufferError) -> T {
        _ = try checkedEnd(at: index, width: T.byteWidth, limit: bytes.count)
        return loadLittleEndian(T.self, from: bytes, at: index)
    }

    /// Reads a scalar at `index` and also requires `index` to be a multiple
    /// of the scalar width, as the format demands for fields and elements.
    // @inline(__always): metatype parameter, see "Metatype parameters" in VectorReader.swift.
    @inlinable @inline(__always)
    public func readAligned<T: FlatBufferScalar>(
        _: T.Type, at index: Int
    ) throws(FlatBufferError) -> T {
        _ = try checkedEnd(at: index, width: T.byteWidth, limit: bytes.count)
        try checkAlignment(index, T.byteWidth)
        return loadLittleEndian(T.self, from: bytes, at: index)
    }

    /// Reads a `UInt32` word (offsets and lengths) at `index`.
    @inlinable
    public func readUInt32(at index: Int) throws(FlatBufferError) -> UInt32 {
        try read(UInt32.self, at: index)
    }
}
