/// Slot memory of the one open table (§4.4). The output storage belongs to
/// the enclosing `FlatBufferBuilder`.
///
/// `slots[i]` is 0 for an absent field, otherwise the writer's `used`
/// right after the field was written: the distance from the end of the
/// storage to the field's first byte (for a reference, to its word).
@usableFromInline
struct TableBuilder<let N: Int> {
    @usableFromInline var slots: InlineArray<N, UInt32>
    /// Slots declared by `startTable`.
    @usableFromInline var fieldCount: Int
    /// Writer `used` when the table was opened.
    @usableFromInline var startUsed: Int
    /// One past the highest written slot: the vtable keeps `usedSlots` slots
    /// and drops the absent ones at the end.
    @usableFromInline var usedSlots: Int

    @inlinable
    init() {
        slots = InlineArray(repeating: 0)
        fieldCount = 0
        startUsed = 0
        usedSlots = 0
    }

    @inlinable
    mutating func clear() {
        fieldCount = 0
        startUsed = 0
        usedSlots = 0
    }

    /// `vBytes = 4 + 2 × slotCount`, checked against the `UInt16` vtable
    /// size: at most `FlatBufferLimits.maxVTableSlots` (32765) slots.
    @inlinable
    static func vtableByteCount(slotCount: Int) throws(FlatBufferError) -> Int {
        guard slotCount >= 0 else { throw .invalidSlot }
        guard slotCount <= FlatBufferLimits.maxVTableSlots else { throw .objectTooLarge }
        return 4 &+ 2 &* slotCount
    }
}

extension FlatBufferBuilder {
    /// Opens a table with `fieldCount` physical slots (the schema's field
    /// IDs `0 ..< fieldCount`, deprecated fields and both union slots
    /// included). An empty table is allowed.
    ///
    /// Throws `invalidState` outside the idle state, `invalidSlot` for a
    /// negative count, `objectTooLarge` above 32765 slots and
    /// `vtableCapacityExceeded` above `N`; nothing is written either way.
    @inlinable
    @_lifetime(self: copy self)
    public mutating func startTable(fieldCount: Int) throws(FlatBufferError) {
        do throws(FlatBufferError) {
            try require(.idle)
            _ = try TableBuilder<N>.vtableByteCount(slotCount: fieldCount)
            guard fieldCount <= N else { throw .vtableCapacityExceeded }
            var i = 0
            while i < fieldCount {
                table.slots[i] = 0
                i &+= 1
            }
            table.fieldCount = fieldCount
            table.startUsed = writer.used
            table.usedSlots = 0
            state = .table
        } catch {
            throw fail(error)
        }
    }

    /// Adds a scalar field unless its bit pattern equals `defaultValue`;
    /// an omitted field reads back as the schema default.
    ///
    /// The comparison is bitwise, so `-0.0` against a default of `0` and
    /// NaN payloads are written, never silently changed. (`flatc` compares
    /// with `==` and would drop `-0.0`.)
    @inlinable
    @_lifetime(self: copy self)
    public mutating func add<T: FlatBufferScalar>(
        slot: Int, value: T, default defaultValue: T
    ) throws(FlatBufferError) {
        do throws(FlatBufferError) {
            try checkSlot(slot)
            guard value.wireBits != defaultValue.wireBits else { return }
            try writeScalar(value, slot: slot)
        } catch {
            throw fail(error)
        }
    }

    /// Always writes a scalar field, even when it equals the schema default:
    /// for optional scalars and for callers that need the field present.
    @inlinable
    @_lifetime(self: copy self)
    public mutating func add<T: FlatBufferScalar>(
        slot: Int, value: T
    ) throws(FlatBufferError) {
        do throws(FlatBufferError) {
            try checkSlot(slot)
            try writeScalar(value, slot: slot)
        } catch {
            throw fail(error)
        }
    }

    /// Optional scalar (`field:T = null`): `nil` leaves the field absent,
    /// any other value, zero included, is written.
    @inlinable
    @_lifetime(self: copy self)
    public mutating func addOptional<T: FlatBufferScalar>(
        slot: Int, value: T?
    ) throws(FlatBufferError) {
        do throws(FlatBufferError) {
            try checkSlot(slot)
            guard let value else { return }
            try writeScalar(value, slot: slot)
        } catch {
            throw fail(error)
        }
    }

    /// Adds a reference to an object finished before this table was opened.
    /// Throws `invalidOffset` when `target` is zero, not a multiple of 4, or
    /// lies beyond the bytes written before `startTable`.
    ///
    /// Precondition: `target` comes from this builder in the current session.
    /// Only the range and the alignment are checked, so an offset from
    /// another builder or an earlier session is not always detected.
    @inlinable
    @_lifetime(self: copy self)
    public mutating func addOffset<K>(
        slot: Int, target: Offset<K>
    ) throws(FlatBufferError) {
        do throws(FlatBufferError) {
            try checkSlot(slot)
            try checkDuplicate(slot)
            try checkTarget(target.position)
            try writeReference(slot: slot, distance: target.position)
        } catch {
            throw fail(error)
        }
    }

    /// Closes the table: writes its `soffset` word and its own vtable, and
    /// returns the table's offset. Trailing absent slots are not stored.
    ///
    /// Throws `objectTooLarge` when the table body (from its `soffset` word
    /// to its last field, padding included) exceeds 65535 bytes.
    // @inline(__always): metatype parameter, see "Metatype parameters" in VectorReader.swift.
    @inlinable @inline(__always)
    @_lifetime(self: copy self)
    public mutating func endTable<K>(as kind: K.Type) throws(FlatBufferError) -> Offset<K> {
        Offset(distance: try closeTable())
    }

    /// `endTable` without the kind: returns the table distance `t`.
    @inlinable
    @_lifetime(self: copy self)
    mutating func closeTable() throws(FlatBufferError) -> Int {
        do throws(FlatBufferError) {
            try require(.table)
            let k = table.usedSlots
            let vBytes = try TableBuilder<N>.vtableByteCount(slotCount: k)
            // Everything is measured before the first byte is written.
            let pad = try writer.padding(alignment: 4, extra: 0)
            let t = try checkedAdd(try checkedAdd(writer.used, pad), 4)
            let objectBytes = t &- table.startUsed
            guard objectBytes <= Int(UInt16.max) else { throw .objectTooLarge }
            try writer.prep(alignment: 4, extra: 0, blockBytes: 4 &+ vBytes)

            try writer.push(Int32(0))           // soffset placeholder at t
            var i = k
            while i > 0 {
                i &-= 1
                let fieldDistance = Int(truncatingIfNeeded: table.slots[i])
                // A written field lies inside the body: 4 ≤ t − distance < objectBytes.
                let f = fieldDistance == 0 ? 0 : t &- fieldDistance
                try writer.push(UInt16(truncatingIfNeeded: f))
            }
            try writer.push(UInt16(truncatingIfNeeded: objectBytes))
            try writer.push(UInt16(truncatingIfNeeded: vBytes))
            let v = writer.used
            // V = T − s; the vtable lies just before the table: s = vBytes.
            try writer.overwrite(Int32(truncatingIfNeeded: v &- t), atDistance: t)
            table.clear()
            state = .idle
            return t
        } catch {
            throw fail(error)
        }
    }

    /// Whether `slot` of the open table has been written: an explicitly
    /// written zero counts, a suppressed default does not. Throws
    /// `invalidState` when no table is open and `invalidSlot` outside the
    /// declared field count; never changes the builder's state.
    ///
    /// Lets a binding check `required` fields before `endTable`. On `false`
    /// it calls `abandon()` and throws `missingRequiredField`; on an error
    /// it calls `abandon()` and rethrows that error.
    @inlinable
    public func hasField(_ slot: Int) throws(FlatBufferError) -> Bool {
        try checkSlot(slot)
        return table.slots[slot] != 0
    }

    // MARK: - Internals
    //
    // The short checks are always inlined: a call costs more than the check,
    // in time on the host and in code size on the MCUs.

    /// The table is open and `slot` is one of its declared slots.
    @inlinable @inline(__always)
    func checkSlot(_ slot: Int) throws(FlatBufferError) {
        try require(.table)
        guard slot >= 0, slot < table.fieldCount else { throw .invalidSlot }
    }

    /// `slot` has not been written yet in this table.
    @inlinable @inline(__always)
    func checkDuplicate(_ slot: Int) throws(FlatBufferError) {
        guard table.slots[slot] == 0 else { throw .duplicateSlot }
    }

    /// A reference target of the open table: every target (table, string,
    /// vector) is 4-aligned and must exist before the table was opened.
    @inlinable @inline(__always)
    func checkTarget(_ d: Int) throws(FlatBufferError) {
        guard d > 0, d <= table.startUsed, d & 3 == 0 else { throw .invalidOffset }
    }

    /// Writes the reference word to an already checked target and records
    /// `slot` (checked and free).
    @inlinable
    @_lifetime(self: copy self)
    mutating func writeReference(slot: Int, distance d: Int) throws(FlatBufferError) {
        try writer.prep(alignment: 4, extra: 0, blockBytes: 4)
        let u = writer.used
        try writer.push(UInt32(truncatingIfNeeded: u &+ 4 &- d))
        record(slot)
    }

    /// Writes an aligned scalar and records its slot.
    @inlinable
    @_lifetime(self: copy self)
    mutating func writeScalar<T: FlatBufferScalar>(
        _ value: T, slot: Int
    ) throws(FlatBufferError) {
        try checkDuplicate(slot)
        try writer.pushAligned(value)
        record(slot)
    }

    /// Remembers that `slot` starts at distance `used` from the end.
    @inlinable @inline(__always)
    @_lifetime(self: copy self)
    mutating func record(_ slot: Int) {
        // used ≤ capacity ≤ Int32.max fits UInt32; it is never 0 here.
        table.slots[slot] = UInt32(truncatingIfNeeded: writer.used)
        if slot >= table.usedSlots { table.usedSlots = slot &+ 1 }
    }
}
