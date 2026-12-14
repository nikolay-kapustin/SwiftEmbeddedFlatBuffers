extension FlatBufferBuilder {
    /// Writes the frame header in front of the finished `root` table (§4.5):
    /// `[size?][root U32][ID?]`, padded so that the whole frame length is a
    /// multiple of the largest alignment used in the message.
    ///
    /// With `.sizePrefixed` the prefix stores the frame length without its
    /// own four bytes. `identifier` is written after the root word; `nil`
    /// writes none. Afterwards only `finishedBytes()` and `reset()` are
    /// allowed.
    ///
    /// Throws `invalidState` outside the idle state (an open table included),
    /// `invalidOffset` when `root` is zero, lies beyond the bytes written so
    /// far or is not a multiple of 4, and `bufferTooSmall` when the header
    /// does not fit.
    ///
    /// Precondition: `root` comes from `endTable` of this builder in the
    /// current session (since the last `reset()`). Only the range and the
    /// alignment are checked: an offset from another builder or an earlier
    /// session with a plausible distance is accepted and yields a frame
    /// whose root points at the wrong object.
    @inlinable
    @_lifetime(self: copy self)
    public mutating func finish<K>(
        root: Offset<K>, framing: Framing = .plain, identifier: FileIdentifier? = nil
    ) throws(FlatBufferError) {
        do throws(FlatBufferError) {
            try require(.idle)
            let d = root.position
            guard d > 0, d <= writer.used, d & 3 == 0 else { throw .invalidOffset }
            let idBytes = identifier == nil ? 0 : FileIdentifier.byteCount
            let header = 4 &+ idBytes &+ framing.prefixBytes
            // Reserves padding and the whole header at once.
            try writer.prep(alignment: writer.maxAlign, extra: header, blockBytes: header)
            if let identifier {
                try writer.pushBytes(identifier.bytes.span)
            }
            let u = writer.used
            try writer.push(UInt32(truncatingIfNeeded: u &+ 4 &- d))
            if framing == .sizePrefixed {
                // Frame length before the prefix itself is added.
                try writer.push(UInt32(truncatingIfNeeded: writer.used))
            }
            state = .finished
        } catch {
            throw fail(error)
        }
    }

    /// The finished frame `head ..< C`, borrowed from the builder: no write
    /// or `reset()` is possible while it is in use. The free space on the
    /// left is never part of it.
    ///
    /// Throws `invalidState` unless `finish` succeeded; does not change the
    /// builder state.
    @inlinable
    @_lifetime(borrow self)
    public borrowing func finishedBytes() throws(FlatBufferError) -> Span<UInt8> {
        guard state == .finished else { throw .invalidState }
        return writer.writtenBytes()
    }
}
