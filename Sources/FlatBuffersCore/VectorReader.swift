// Vectors: `[n: U32][n elements]` (specification §2.2, §3.4).

/// Marker kind of a table element: `VectorReader<TableRef<K>>` for `[K]`.
public enum TableRef<Kind> {}

/// A borrowed vector of a message: the data start `D`, the element count
/// and the stride. Elements are read in place on each access; nothing is
/// converted or copied.
///
/// `Element` selects the accessor: a `FlatBufferScalar` (`element(at:)`),
/// `StringRef` (`string(at:)`), `TableRef<K>` (`table(at:)`) or
/// `StructRef<K>` (`structElement(at:)`). Checking the vector does not
/// check the targets of its reference elements: each access does.
public struct VectorReader<Element>: ~Escapable {
    /// The whole message. Never copied.
    public let bytes: Span<UInt8>
    /// Data start `D = Q + 4`, right after the length word.
    public let start: Int
    /// Number of elements `n`.
    public let count: Int
    /// Distance between elements: the scalar width, 4 for references, the
    /// full struct size (trailing padding included) for structs.
    public let stride: Int
    @usableFromInline let headerEnd: Int

    /// Validates the vector whose length word is at `q`.
    ///
    /// Errors: `outOfBounds` (length word, or `n × stride` bytes beyond the
    /// message), `invalidAlignment` (`q` not a multiple of 4, or `D` not a
    /// multiple of `alignment` when `n > 0`; an empty vector may have
    /// unaligned data, as official builders can skip that padding).
    /// Precondition: `stride > 0`, `alignment` a power of two.
    @inlinable
    @_lifetime(copy bytes)
    init(
        _ bytes: Span<UInt8>, at q: Int, stride: Int, alignment: Int, headerEnd: Int
    ) throws(FlatBufferError) {
        let length = bytes.count
        let data = try checkedEnd(at: q, width: 4, limit: length)
        try checkAlignment(q, 4)
        let n = loadLittleEndian(UInt32.self, from: bytes, at: q)
        // n × stride ≤ L − D without a division (Cortex-M0 has no divide
        // instruction): an n that does not fit in Int cannot fit in the
        // message either, and an overflowing product is out of bounds too.
        guard n <= UInt32(truncatingIfNeeded: Int.max) else { throw .outOfBounds }
        let count = Int(truncatingIfNeeded: n)
        let (needed, overflow) = count.multipliedReportingOverflow(by: stride)
        guard !overflow, needed <= length &- data else { throw .outOfBounds }
        if count > 0 { try checkAlignment(data, alignment) }
        self.bytes = bytes
        self.start = data
        self.count = count
        self.stride = stride
        self.headerEnd = headerEnd
    }

    @inlinable public var isEmpty: Bool { count == 0 }

    /// Position of element `index`; `indexOutOfRange` outside `0 ..< count`.
    @inlinable
    func position(of index: Int) throws(FlatBufferError) -> Int {
        guard index >= 0, index < count else { throw .indexOutOfRange }
        // index × stride < count × stride ≤ L − D: no overflow.
        return start &+ index &* stride
    }
}

extension VectorReader where Element: FlatBufferScalar {
    /// Element `index` of a scalar vector.
    @inlinable
    public func element(at index: Int) throws(FlatBufferError) -> Element {
        let p = try position(of: index)
        return loadLittleEndian(Element.self, from: bytes, at: p)
    }
}

extension VectorReader where Element == StringRef {
    /// String element `index`: its word points forward from itself.
    @inlinable
    @_lifetime(copy self)
    public func string(at index: Int) throws(FlatBufferError) -> FBStringView {
        let p = try position(of: index)
        return try stringView(in: bytes, at: try forwardTarget(in: bytes, word: p))
    }
}

extension VectorReader {
    /// Table element `index`: its word points forward from itself.
    @inlinable
    @_lifetime(copy self)
    public func table<K>(at index: Int) throws(FlatBufferError) -> TableReader
    where Element == TableRef<K> {
        let p = try position(of: index)
        let target = try forwardTarget(in: bytes, word: p)
        return try TableReader(bytes, table: target, headerEnd: headerEnd)
    }

    /// Struct element `index`: `stride` bytes in place.
    @inlinable
    @_lifetime(copy self)
    public func structElement<K>(at index: Int) throws(FlatBufferError) -> StructView
    where Element == StructRef<K> {
        let p = try position(of: index)
        return StructView(bytes: bytes.extracting(p ..< p &+ stride))
    }
}

// MARK: - Vector fields of a table

// Metatype parameters (workaround, Swift 6.4.3).
// Every public API that takes a metatype as a type tag (`of: T.Type`,
// `as: K.Type`, `_: T.Type`) is `@inline(__always)`, with any sizable body
// moved to an internal function without the metatype. If such a call is
// not inlined, the caller passes the metatype and the type's metadata is
// emitted. On 32-bit targets the metadata of an 8-byte scalar carries
// boxing value witnesses that call atomics, which ARMv6-M lacks: the
// Cortex-M0 probe then fails to link (`__atomic_load_4`, ...).
// Re-check on a new Swift release: drop the attribute and run
// `sh Scripts/podman-test.sh cortex-m0`; keep it while the link fails.
extension TableReader {
    /// Vector of `T` (`[bool]`, `[ubyte]` … `[double]`, enums by their
    /// underlying type), or `nil` when absent.
    // @inline(__always): metatype parameter, see "Metatype parameters" in VectorReader.swift.
    @inlinable @inline(__always)
    @_lifetime(copy self)
    public func vector<T: FlatBufferScalar>(
        of _: T.Type, slot: Int
    ) throws(FlatBufferError) -> VectorReader<T>? {
        guard let q = try referenceTarget(slot: slot) else { return nil }
        return try VectorReader(
            bytes, at: q, stride: T.byteWidth, alignment: T.byteWidth, headerEnd: headerEnd)
    }

    /// `[string]`, or `nil` when absent.
    @inlinable
    @_lifetime(copy self)
    public func stringVector(slot: Int) throws(FlatBufferError) -> VectorReader<StringRef>? {
        guard let q = try referenceTarget(slot: slot) else { return nil }
        return try VectorReader(bytes, at: q, stride: 4, alignment: 4, headerEnd: headerEnd)
    }

    /// `[K]` of tables, or `nil` when absent.
    // @inline(__always): metatype parameter, see "Metatype parameters" in VectorReader.swift.
    @inlinable @inline(__always)
    @_lifetime(copy self)
    public func tableVector<K>(
        of _: K.Type, slot: Int
    ) throws(FlatBufferError) -> VectorReader<TableRef<K>>? {
        guard let q = try referenceTarget(slot: slot) else { return nil }
        return try VectorReader(bytes, at: q, stride: 4, alignment: 4, headerEnd: headerEnd)
    }

    /// `[K]` of structs with the schema `size` (padding included) and
    /// `alignment`, or `nil` when absent.
    // @inline(__always): metatype parameter, see "Metatype parameters" in VectorReader.swift.
    @inlinable @inline(__always)
    @_lifetime(copy self)
    public func structVector<K>(
        of _: K.Type, slot: Int, size: Int, alignment: Int
    ) throws(FlatBufferError) -> VectorReader<StructRef<K>>? {
        try checkStructLayout(size: size, alignment: alignment)
        guard let q = try referenceTarget(slot: slot) else { return nil }
        return try VectorReader(
            bytes, at: q, stride: size, alignment: alignment, headerEnd: headerEnd)
    }
}
