// Vectors of forward references: `[string]`, `[Table]` and the value
// vector of a union vector (specification §2.2, §4.3). Every word points
// forward from its own position to an object written earlier.

/// Something a reference word can point to: a finished object at a known
/// distance from the end of the storage. Internal: only `Offset` and
/// `UnionOffset` conform, so no caller can forge a target.
@usableFromInline
protocol ReferenceTarget: BitwiseCopyable {
    /// Distance of the target from the end of the storage, `> 0`.
    var targetDistance: Int { get }
}

extension Offset: ReferenceTarget {
    @inlinable var targetDistance: Int { position }
}

extension FlatBufferBuilder {
    /// Writes `[string]` from strings created earlier in this session.
    @inlinable
    @_lifetime(self: copy self)
    public mutating func createStringVector(
        _ strings: Span<Offset<StringRef>>
    ) throws(FlatBufferError) -> Offset<VectorRef<StringRef>> {
        do throws(FlatBufferError) {
            try require(.idle)
            return Offset(distance: try writeReferenceVector(strings))
        } catch {
            throw fail(error)
        }
    }

    /// Writes `[K]` from tables finished earlier in this session.
    @inlinable
    @_lifetime(self: copy self)
    public mutating func createTableVector<K>(
        _ tables: Span<Offset<K>>
    ) throws(FlatBufferError) -> Offset<VectorRef<TableRef<K>>> {
        do throws(FlatBufferError) {
            try require(.idle)
            return Offset(distance: try writeReferenceVector(tables))
        } catch {
            throw fail(error)
        }
    }

    /// Writes a vector of forward references and returns its distance.
    ///
    /// Every target is checked before the first byte is written: it must be
    /// a 4-aligned object written earlier (`0 < d ≤ used`), otherwise
    /// `invalidOffset`. There is no absent element: a union vector stores
    /// NONE as a zero word, which v1 does not write (decision Q15-2).
    @inlinable
    @_lifetime(self: copy self)
    mutating func writeReferenceVector<R: ReferenceTarget>(
        _ targets: Span<R>
    ) throws(FlatBufferError) -> Int {
        try checkReferences(targets)
        return try pushReferences(targets)
    }

    /// Every target is a 4-aligned object written earlier.
    // @inline(__always) here and below: as separate functions the two halves
    // cost 64 bytes of peak stack on Cortex-M0.
    @inlinable @inline(__always)
    func checkReferences<R: ReferenceTarget>(_ targets: Span<R>) throws(FlatBufferError) {
        let used = writer.used
        var i = 0
        while i < targets.count {
            let d = targets[i].targetDistance
            guard d > 0, d <= used, d & 3 == 0 else { throw .invalidOffset }
            i &+= 1
        }
    }

    /// Writes the vector of already checked targets.
    @inlinable @inline(__always)
    @_lifetime(self: copy self)
    mutating func pushReferences<R: ReferenceTarget>(
        _ targets: Span<R>
    ) throws(FlatBufferError) -> Int {
        let n = targets.count
        let m = try checkedMultiply(n, 4)
        let block = try checkedAdd(m, 4)
        try writer.prep(alignment: 4, extra: m, blockBytes: block)
        // Each word points forward from its own position (§4.2).
        var i = n
        while i > 0 {
            i &-= 1
            let u = writer.used
            try writer.push(UInt32(truncatingIfNeeded: u &+ 4 &- targets[i].targetDistance))
        }
        try writer.push(UInt32(truncatingIfNeeded: n))
        return writer.used
    }
}
