// Frame and root resolution (specification §3.3, steps 1–2).

extension BufferReader {
    /// Validates the frame and the path to the root table and returns a
    /// reader for it. Only the root's own header and vtable are checked:
    /// fields are validated when they are read, and a full graph check is a
    /// separate operation.
    ///
    /// - Parameters:
    ///   - framing: `.sizePrefixed` requires `U32(0) == count − 4`.
    ///   - identifier: when non-nil, all four bytes at `R + 4` must match.
    ///     When nil the identifier is neither read nor assumed present.
    ///
    /// Errors, in check order: `arithmeticOverflow` (message `≥ 2³¹`),
    /// `outOfBounds` (header missing), `invalidSizePrefix`,
    /// `invalidFileIdentifier`, `invalidOffset` (root inside the header),
    /// `outOfBounds` (root beyond the frame), `invalidAlignment`, then the
    /// table checks of `TableReader`.
    @inlinable
    @_lifetime(copy self)
    public borrowing func root(
        framing: Framing = .plain, identifier: FileIdentifier? = nil
    ) throws(FlatBufferError) -> TableReader {
        let length = bytes.count
        guard length <= FlatBufferLimits.maxMessageLength else {
            throw .arithmeticOverflow
        }
        let r = framing.prefixBytes
        let idBytes = identifier == nil ? 0 : FileIdentifier.byteCount
        // R + 4 + idBytes ≤ 12: no overflow possible.
        let headerEnd = r &+ 4 &+ idBytes
        guard headerEnd <= length else { throw .outOfBounds }

        if framing == .sizePrefixed {
            let size = loadLittleEndian(UInt32.self, from: bytes, at: 0)
            // length − 4 ≥ 0 here and fits in UInt32 (length < 2³¹).
            guard size == UInt32(truncatingIfNeeded: length &- 4) else {
                throw .invalidSizePrefix
            }
        }

        if let expected = identifier {
            let at = r &+ 4
            guard bytes[at] == expected.bytes[0], bytes[at &+ 1] == expected.bytes[1],
                  bytes[at &+ 2] == expected.bytes[2], bytes[at &+ 3] == expected.bytes[3]
            else { throw .invalidFileIdentifier }
        }

        let d = loadLittleEndian(UInt32.self, from: bytes, at: r)
        // d ≥ 4 + idBytes: the root may not point into its own header.
        guard d >= UInt32(truncatingIfNeeded: 4 &+ idBytes) else { throw .invalidOffset }
        // T = R + d inside the frame, compared in UInt32 so that any d,
        // including UInt32.max, is rejected without narrowing.
        guard d <= UInt32(truncatingIfNeeded: length &- r) else { throw .outOfBounds }
        let table = r &+ Int(truncatingIfNeeded: d)
        return try TableReader(bytes, table: table, headerEnd: headerEnd)
    }
}
