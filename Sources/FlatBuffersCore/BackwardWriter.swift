/// Writes blocks from the end of caller-owned storage towards its start.
///
/// ```text
/// index   0             head                         C
///         [ free         |  previously written bytes  )
///             ← growth   |←────────── used ─────────→|
/// ```
///
/// A position is identified by its distance from the end (`used` right
/// after the block was written); distances stay valid while the message
/// grows to the left. Only `head ..< C` is ever published.
///
/// Every mutating operation validates arithmetic and space first and
/// leaves the writer untouched when it throws.
@usableFromInline
struct BackwardWriter: ~Copyable, ~Escapable {
    @usableFromInline var storage: MutableSpan<UInt8>
    @usableFromInline var head: Int
    @usableFromInline var maxAlign: Int

    /// Takes exclusive access to already initialised storage of capacity
    /// `C ≤ FlatBufferLimits.maxMessageLength`.
    @inlinable
    @_lifetime(copy storage)
    init(_ storage: consuming MutableSpan<UInt8>) throws(FlatBufferError) {
        guard storage.count <= FlatBufferLimits.maxMessageLength else {
            throw .arithmeticOverflow
        }
        head = storage.count
        maxAlign = 4
        self.storage = storage
    }

    /// Capacity `C`.
    @inlinable var capacity: Int { storage.count }

    /// Bytes written so far: `C − head`.
    @inlinable var used: Int { storage.count &- head }

    /// Bytes still free on the left: `head`.
    @inlinable var available: Int { head }

    /// Forgets all metadata. Old bytes are not erased.
    @inlinable
    @_lifetime(self: copy self)
    mutating func reset() {
        head = storage.count
        maxAlign = 4
    }

    /// Number of zero bytes `prep(alignment, extra)` would insert so that,
    /// after `extra` more bytes are written, the next byte to the left sits
    /// at a distance that is a multiple of `alignment`.
    @inlinable
    func padding(alignment: Int, extra: Int) throws(FlatBufferError) -> Int {
        try padding(from: used, alignment: alignment, extra: extra)
    }

    /// `padding(alignment:extra:)` as if `start` bytes had been written.
    @inlinable @inline(__always)
    func padding(from start: Int, alignment: Int, extra: Int) throws(FlatBufferError) -> Int {
        try checkPowerOfTwo(alignment)
        guard extra >= 0 else { throw .arithmeticOverflow }
        let target = try checkedAdd(start, extra)
        let remainder = target & (alignment &- 1)
        return (alignment &- remainder) & (alignment &- 1)
    }

    /// `used` after `prep(alignment, extra, blockBytes)` and its block,
    /// starting from `start` written bytes. Writes nothing: an operation of
    /// several blocks chains these to measure all of them, then calls
    /// `requireCapacity` once before its first write.
    @inlinable
    func blockEnd(
        from start: Int, alignment: Int, extra: Int, blockBytes: Int
    ) throws(FlatBufferError) -> Int {
        let pad = try padding(from: start, alignment: alignment, extra: extra)
        return try checkedAdd(try checkedAdd(start, pad), blockBytes)
    }

    /// Throws `bufferTooSmall` unless `end` bytes in total fit the storage.
    @inlinable
    func requireCapacity(_ end: Int) throws(FlatBufferError) {
        guard end <= storage.count else { throw .bufferTooSmall }
    }

    /// `prep(a, extra)`: reserves `pad + blockBytes`, writes `pad` zeros and
    /// records `a` in `maxAlign`. `blockBytes` is the full size of the block
    /// that follows (`blockBytes ≥ extra`), so a successful `prep`
    /// guarantees the block fits.
    /// Returns `pad`. Throws `bufferTooSmall` without any change when the
    /// whole block does not fit.
    // Always inlined: the alignment is nearly always a constant, which
    // removes most of the checks at the call.
    @inlinable @inline(__always)
    @_lifetime(self: copy self)
    @discardableResult
    mutating func prep(
        alignment: Int, extra: Int, blockBytes: Int
    ) throws(FlatBufferError) -> Int {
        // `extra` bytes are part of the block that follows the padding.
        guard extra >= 0, blockBytes >= extra else { throw .arithmeticOverflow }
        let pad = try padding(alignment: alignment, extra: extra)
        let need = try checkedAdd(pad, blockBytes)
        guard need <= head else { throw .bufferTooSmall }
        fillZeros(pad)
        if alignment > maxAlign { maxAlign = alignment }
        return pad
    }

    /// Writes `count` zero bytes to the left. Caller has checked the space.
    @inlinable
    @_lifetime(self: copy self)
    mutating func fillZeros(_ count: Int) {
        var i = 0
        while i < count {
            head &-= 1
            storage[head] = 0
            i &+= 1
        }
    }

    /// Writes zero bytes after checking the space.
    @inlinable
    @_lifetime(self: copy self)
    mutating func pushZeros(_ count: Int) throws(FlatBufferError) {
        guard count >= 0 else { throw .arithmeticOverflow }
        guard count <= head else { throw .bufferTooSmall }
        fillZeros(count)
    }

    /// Writes one scalar to the left of `head`, without alignment.
    @inlinable
    @_lifetime(self: copy self)
    mutating func push<T: FlatBufferScalar>(_ value: T) throws(FlatBufferError) {
        guard T.byteWidth <= head else { throw .bufferTooSmall }
        head &-= T.byteWidth
        storeLittleEndian(value, into: &storage, at: head)
    }

    /// `prep(w, 0)` followed by the scalar itself.
    @inlinable
    @_lifetime(self: copy self)
    mutating func pushAligned<T: FlatBufferScalar>(_ value: T) throws(FlatBufferError) {
        try prep(alignment: T.byteWidth, extra: 0, blockBytes: T.byteWidth)
        head &-= T.byteWidth
        storeLittleEndian(value, into: &storage, at: head)
    }

    /// Copies `source` so that it ends at the old `head`, preserving order.
    @inlinable
    @_lifetime(self: copy self)
    mutating func pushBytes(_ source: Span<UInt8>) throws(FlatBufferError) {
        guard source.count <= head else { throw .bufferTooSmall }
        let start = head &- source.count
        var i = 0
        while i < source.count {
            storage[start &+ i] = source[i]
            i &+= 1
        }
        head = start
    }

    /// Overwrites an already written scalar whose first byte lies at
    /// distance `distance` from the end (`distance` = `used` right after it
    /// was written).
    @inlinable
    @_lifetime(self: copy self)
    mutating func overwrite<T: FlatBufferScalar>(
        _ value: T, atDistance distance: Int
    ) throws(FlatBufferError) {
        guard distance >= T.byteWidth, distance <= used else { throw .invalidOffset }
        storeLittleEndian(value, into: &storage, at: storage.count &- distance)
    }

    /// The written range `head ..< C`, borrowed from the writer.
    @inlinable
    @_lifetime(borrow self)
    func writtenBytes() -> Span<UInt8> {
        storage.span.extracting(head ..< storage.count)
    }
}
