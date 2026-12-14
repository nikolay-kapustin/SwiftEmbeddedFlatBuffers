// Writing inline structs (Q16, option A): a binding fills a fixed-size
// `StructBuffer`, the builder copies exactly `Size` bytes into a table field
// or a vector. No heap; the buffer is never kept by the builder.

/// The wire image of one struct of `Size` bytes (padding included), filled
/// field by field at schema offsets. All bytes start as zero, so padding
/// is always zero. Field values are encoded little-endian by the core; the
/// Swift memory layout of any type is never copied.
public struct StructBuffer<let Size: Int>: BitwiseCopyable, Sendable {
    @usableFromInline var storage: InlineArray<Size, UInt8>

    /// An all-zero buffer. Throws `outOfBounds` unless `Size > 0` (checked
    /// before the storage exists: a negative count would trap).
    @inlinable
    public init() throws(FlatBufferError) {
        guard Size > 0 else { throw .outOfBounds }
        storage = InlineArray(repeating: 0)
    }

    /// Struct size in bytes.
    @inlinable public static var size: Int { Size }

    /// Sets every byte, padding included, back to zero: prepares the buffer
    /// for the next element of a vector.
    @inlinable
    public mutating func clear() {
        var i = 0
        while i < Size {
            storage[i] = 0
            i &+= 1
        }
    }

    /// Stores a scalar field at byte `offset`. The range is checked before
    /// the alignment: `outOfBounds` past the struct end, `invalidAlignment`
    /// when `offset` is not a multiple of the width. Nothing is written on
    /// error.
    @inlinable
    public mutating func store<T: FlatBufferScalar>(
        _ value: T, at offset: Int
    ) throws(FlatBufferError) {
        _ = try checkedEnd(at: offset, width: T.byteWidth, limit: Size)
        try checkAlignment(offset, T.byteWidth)
        var bytes = storage.mutableSpan
        storeLittleEndian(value, into: &bytes, at: offset)
    }

    /// Copies raw bytes (a `[ubyte:N]` or `[byte:N]` array) to `offset`.
    /// `outOfBounds` when they do not fit; nothing is written on error.
    @inlinable
    public mutating func storeBytes(
        _ source: Span<UInt8>, at offset: Int
    ) throws(FlatBufferError) {
        _ = try checkedEnd(at: offset, width: source.count, limit: Size)
        var i = 0
        while i < source.count {
            storage[offset &+ i] = source[i]
            i &+= 1
        }
    }

    /// Reads back a scalar stored at `offset`, with the same checks.
    // @inline(__always): metatype parameter, see "Metatype parameters" in VectorReader.swift.
    @inlinable @inline(__always)
    public func load<T: FlatBufferScalar>(
        _: T.Type, at offset: Int
    ) throws(FlatBufferError) -> T {
        _ = try checkedEnd(at: offset, width: T.byteWidth, limit: Size)
        try checkAlignment(offset, T.byteWidth)
        return loadLittleEndian(T.self, from: storage.span, at: offset)
    }

    /// The struct image, borrowed.
    @inlinable
    public var bytes: Span<UInt8> {
        @_lifetime(borrow self) get { storage.span }
    }
}

extension FlatBufferBuilder {
    /// Adds an inline struct field: copies `buffer` into the open table at
    /// an address aligned to `alignment` (the schema struct alignment,
    /// `force_align` included). The buffer is only read, never changed.
    ///
    /// Checks, before any write: state, slot, duplicate, layout (`Size` a
    /// multiple of the power-of-two `alignment`), space including padding.
    ///
    /// The buffer is `inout` on purpose (decision Q17): with Swift 6.4.3 a
    /// `borrowing` parameter of this size is copied onto the callee's stack
    /// to form its span (`Size` extra bytes per call; 1040 B on the 512-byte
    /// probe). Re-measure with newer compilers before relaxing it
    /// (`sh Scripts/podman-test.sh cortex-m0`, `fb_probe_large_struct`).
    /// Always inlined so the body without `Size` is shared by every size.
    @inlinable @inline(__always)
    @_lifetime(self: copy self)
    public mutating func addStruct<let Size: Int>(
        slot: Int, buffer: inout StructBuffer<Size>, alignment: Int
    ) throws(FlatBufferError) {
        try addStructBytes(slot: slot, bytes: buffer.bytes, alignment: alignment)
    }

    /// `addStruct` on the bytes of one struct; `bytes.count` is its size.
    @inlinable
    @_lifetime(self: copy self)
    mutating func addStructBytes(
        slot: Int, bytes: Span<UInt8>, alignment: Int
    ) throws(FlatBufferError) {
        do throws(FlatBufferError) {
            try checkSlot(slot)
            try checkDuplicate(slot)
            try checkStructLayout(size: bytes.count, alignment: alignment)
            try writer.prep(alignment: alignment, extra: 0, blockBytes: bytes.count)
            try writer.pushBytes(bytes)
            record(slot)
        } catch {
            throw fail(error)
        }
    }

    /// Starts a vector of `count` structs of `size` bytes each, aligned to
    /// `alignment`, and reserves its whole block: the appends cannot run
    /// out of space. Only `appendStruct` and `endStructVector` are allowed
    /// until the vector ends.
    ///
    /// Errors: `outOfBounds` for a negative count, layout errors (see
    /// `addStruct`), `arithmeticOverflow`, `bufferTooSmall`.
    @inlinable
    @_lifetime(self: copy self)
    public mutating func startStructVector(
        count: Int, size: Int, alignment: Int
    ) throws(FlatBufferError) {
        do throws(FlatBufferError) {
            try require(.idle)
            try checkStructLayout(size: size, alignment: alignment)
            guard count >= 0 else { throw .outOfBounds }
            let m = try checkedMultiply(count, size)
            let block = try checkedAdd(m, 4)
            try writer.prep(alignment: max(4, alignment), extra: m, blockBytes: block)
            vector.count = count
            vector.remaining = count
            vector.elementSize = size
            state = .vector
        } catch {
            throw fail(error)
        }
    }

    /// Appends the next element. The builder writes from the end, so
    /// elements are appended **from the last to the first**. The same
    /// buffer can be cleared and refilled for every element; it is only
    /// read, never changed. `inout` avoids a hidden copy (see `addStruct`).
    ///
    /// Errors: `invalidState` outside a struct vector or after the declared
    /// count, `outOfBounds` when `Size` differs from the declared size.
    @inlinable @inline(__always)
    @_lifetime(self: copy self)
    public mutating func appendStruct<let Size: Int>(
        _ element: inout StructBuffer<Size>
    ) throws(FlatBufferError) {
        try appendStructBytes(element.bytes)
    }

    /// `appendStruct` on the bytes of one element.
    @inlinable
    @_lifetime(self: copy self)
    mutating func appendStructBytes(_ bytes: Span<UInt8>) throws(FlatBufferError) {
        do throws(FlatBufferError) {
            try require(.vector)
            guard vector.remaining > 0 else { throw .invalidState }
            guard bytes.count == vector.elementSize else { throw .outOfBounds }
            try writer.pushBytes(bytes)  // space reserved at start
            vector.remaining &-= 1
        } catch {
            throw fail(error)
        }
    }

    /// Ends the struct vector after exactly the declared number of
    /// elements (`invalidState` otherwise) and returns its offset.
    // @inline(__always): metatype parameter, see "Metatype parameters" in VectorReader.swift.
    @inlinable @inline(__always)
    @_lifetime(self: copy self)
    public mutating func endStructVector<K>(
        as kind: K.Type
    ) throws(FlatBufferError) -> Offset<VectorRef<StructRef<K>>> {
        Offset(distance: try closeStructVector())
    }

    /// `endStructVector` without the kind: returns the vector distance.
    @inlinable
    @_lifetime(self: copy self)
    mutating func closeStructVector() throws(FlatBufferError) -> Int {
        do throws(FlatBufferError) {
            try require(.vector)
            guard vector.remaining == 0 else { throw .invalidState }
            try writer.push(UInt32(truncatingIfNeeded: vector.count))
            vector = VectorProgress()
            state = .idle
            return writer.used
        } catch {
            throw fail(error)
        }
    }

    /// Convenience: a struct vector from ready buffers, in their order.
    // @inline(__always): metatype parameter, see "Metatype parameters" in VectorReader.swift.
    @inlinable @inline(__always)
    @_lifetime(self: copy self)
    public mutating func createStructVector<K, let Size: Int>(
        _ elements: Span<StructBuffer<Size>>, alignment: Int, as kind: K.Type
    ) throws(FlatBufferError) -> Offset<VectorRef<StructRef<K>>> {
        Offset(distance: try writeStructVector(elements, alignment: alignment))
    }

    /// `createStructVector` without the kind: returns the vector distance.
    @inlinable
    @_lifetime(self: copy self)
    mutating func writeStructVector<let Size: Int>(
        _ elements: Span<StructBuffer<Size>>, alignment: Int
    ) throws(FlatBufferError) -> Int {
        // Folded at compile time; documents the slicing below.
        guard MemoryLayout<StructBuffer<Size>>.stride == Size else { throw fail(.outOfBounds) }
        try startStructVector(count: elements.count, size: Size, alignment: alignment)
        // One byte view of all elements, sliced per element: reading
        // `elements[i]` would copy each buffer (see `addStruct`).
        // `StructBuffer<Size>` has stride `Size` (an array of bytes, no padding).
        let all = Span<UInt8>(_bytes: elements.bytes)
        var i = elements.count
        while i > 0 {
            i &-= 1
            let start = i &* Size
            try appendStructBytes(all.extracting(start ..< start &+ Size))
        }
        return try closeStructVector()
    }
}
