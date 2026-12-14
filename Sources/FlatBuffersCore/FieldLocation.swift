// Slot → field position (specification §3.3, steps 5–6).

extension TableReader {
    /// The field offset `f` stored for `slot`, or `nil` when the field is
    /// absent (slot beyond a short vtable, or a zero entry).
    ///
    /// Throws `invalidSlot` for a slot that no vtable can describe and
    /// `invalidVTable` when `f` points outside the object (`4 ≤ f < objectLength`).
    @inlinable
    func fieldOffset(slot: Int) throws(FlatBufferError) -> Int? {
        guard slot >= 0, slot < FlatBufferLimits.maxVTableSlots else { throw .invalidSlot }
        guard slot < slotCount else { return nil }
        // V + 4 + 2 × slot < V + vtableLength ≤ count: validated by init.
        let entry = vtablePosition &+ 4 &+ (slot &<< 1)
        let f = Int(truncatingIfNeeded: loadLittleEndian(UInt16.self, from: bytes, at: entry))
        guard f != 0 else { return nil }
        guard f >= 4, f < objectLength else { throw .invalidVTable }
        return f
    }

    /// Position `P = T + f` of a present field of `width` bytes, after
    /// checking that it lies inside the object and that `P` is a multiple
    /// of `alignment` relative to the message start.
    ///
    /// Throws `invalidVTable` when the field crosses the object end and
    /// `invalidAlignment` for a misaligned field.
    @inlinable
    func fieldPosition(
        slot: Int, width: Int, alignment: Int
    ) throws(FlatBufferError) -> Int? {
        guard let f = try fieldOffset(slot: slot) else { return nil }
        guard width <= objectLength &- f else { throw .invalidVTable }
        // T + f ≤ T + objectLength ≤ count: validated by init.
        let p = position &+ f
        try checkAlignment(p, alignment)
        return p
    }

    /// Target of a forward reference stored in `slot`, or `nil` when absent.
    /// The reference word is 4-byte aligned; the target is `P + U32(P)`,
    /// never `T + …`. An offset below 4 (including 0) is `invalidOffset`,
    /// a target past the message end is `outOfBounds`. The target's own
    /// header is checked by the caller for its kind.
    @inlinable
    func referenceTarget(slot: Int) throws(FlatBufferError) -> Int? {
        guard let p = try fieldPosition(slot: slot, width: 4, alignment: 4) else {
            return nil
        }
        return try forwardTarget(in: bytes, word: p)
    }
}

/// Target `p + U32(p)` of the forward reference word at `p`.
/// Precondition: `p ..< p + 4` lies inside `bytes` and is 4-aligned.
/// An offset below 4 (including 0) is `invalidOffset`, a target past the
/// message end is `outOfBounds`; the target's own header is checked by the
/// caller for its kind. Shared by fields and reference-vector elements.
@inlinable
func forwardTarget(in bytes: Span<UInt8>, word p: Int) throws(FlatBufferError) -> Int {
    let u = loadLittleEndian(UInt32.self, from: bytes, at: p)
    guard u >= 4 else { throw .invalidOffset }
    // count − p fits in UInt32 (count < 2³¹); compare before narrowing.
    guard u <= UInt32(truncatingIfNeeded: bytes.count &- p) else { throw .outOfBounds }
    return p &+ Int(truncatingIfNeeded: u)
}

/// Validates the layout constants of an inline struct: `size > 0`
/// (`outOfBounds` otherwise), `alignment` a positive power of two and
/// `size` a multiple of it (`invalidAlignment` otherwise).
@inlinable
func checkStructLayout(size: Int, alignment: Int) throws(FlatBufferError) {
    guard size > 0 else { throw .outOfBounds }
    try checkPowerOfTwo(alignment)
    guard size & (alignment &- 1) == 0 else { throw .invalidAlignment }
}
