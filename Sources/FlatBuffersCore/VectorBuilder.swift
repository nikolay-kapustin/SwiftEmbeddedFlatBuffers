// Strings and vectors on the write side (specification §4.3). All of them
// are created in the idle state, before the table that refers to them.

/// Marker kind of a vector whose elements are `Element`: a scalar type,
/// `StringRef`, `TableRef<K>` or `StructRef<K>`. Used as `Offset<VectorRef<…>>`.
public enum VectorRef<Element> {}

extension FlatBufferBuilder {
    /// Writes `[n][utf8][00]` and returns the string's offset.
    ///
    /// `utf8` must be well-formed UTF-8 (`invalidUTF8` otherwise); zero
    /// bytes inside are allowed. An empty string still gets its terminator.
    @inlinable
    @_lifetime(self: copy self)
    public mutating func createString(
        _ utf8: Span<UInt8>
    ) throws(FlatBufferError) -> Offset<StringRef> {
        do throws(FlatBufferError) {
            try require(.idle)
            let n = utf8.count
            try validateUTF8(utf8, from: 0, count: n)
            let withTerminator = try checkedAdd(n, 1)
            let block = try checkedAdd(withTerminator, 4)
            // After the NUL and the bytes, the length word is 4-aligned.
            try writer.prep(alignment: 4, extra: withTerminator, blockBytes: block)
            try writer.push(UInt8(0))
            try writer.pushBytes(utf8)
            try writer.push(UInt32(truncatingIfNeeded: n))
            return Offset(distance: writer.used)
        } catch {
            throw fail(error)
        }
    }

    /// Writes `[n][values…]` for a scalar vector (`[bool]` … `[double]`).
    /// The data is aligned to the element width (at least 4), elements keep
    /// their order; an empty vector is just its length word.
    @inlinable
    @_lifetime(self: copy self)
    public mutating func createVector<T: FlatBufferScalar>(
        _ values: Span<T>
    ) throws(FlatBufferError) -> Offset<VectorRef<T>> {
        do throws(FlatBufferError) {
            try require(.idle)
            let n = values.count
            let m = try checkedMultiply(n, T.byteWidth)
            let block = try checkedAdd(m, 4)
            try writer.prep(alignment: max(4, T.byteWidth), extra: m, blockBytes: block)
            var i = n
            while i > 0 {
                i &-= 1
                try writer.push(values[i])
            }
            try writer.push(UInt32(truncatingIfNeeded: n))
            return Offset(distance: writer.used)
        } catch {
            throw fail(error)
        }
    }

    /// Writes `[string]` from strings created earlier in this session.
    @inlinable
    @_lifetime(self: copy self)
    public mutating func createStringVector(
        _ strings: Span<Offset<StringRef>>
    ) throws(FlatBufferError) -> Offset<VectorRef<StringRef>> {
        do throws(FlatBufferError) {
            try require(.idle)
            return Offset(distance: try writeReferenceVector(strings, allowAbsent: false))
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
            return Offset(distance: try writeReferenceVector(tables, allowAbsent: false))
        } catch {
            throw fail(error)
        }
    }

    /// Writes a vector of forward references and returns its distance.
    ///
    /// Every target is checked before the first byte is written: it must be
    /// a 4-aligned object written earlier (`0 < d ≤ used`), otherwise
    /// `invalidOffset`. With `allowAbsent` a zero distance writes a zero
    /// word instead; this is reserved for union vectors (NONE elements) and
    /// not reachable through the public reference-vector API.
    @inlinable
    @_lifetime(self: copy self)
    mutating func writeReferenceVector<K>(
        _ targets: Span<Offset<K>>, allowAbsent: Bool
    ) throws(FlatBufferError) -> Int {
        let n = targets.count
        let used = writer.used
        var i = 0
        while i < n {
            let d = targets[i].position
            let absent = allowAbsent && d == 0
            guard absent || (d > 0 && d <= used && d & 3 == 0) else { throw .invalidOffset }
            i &+= 1
        }
        let m = try checkedMultiply(n, 4)
        let block = try checkedAdd(m, 4)
        try writer.prep(alignment: 4, extra: m, blockBytes: block)
        // Each word points forward from its own position (§4.2).
        i = n
        while i > 0 {
            i &-= 1
            let d = targets[i].position
            if d == 0 {
                try writer.push(UInt32(0))
            } else {
                let u = writer.used
                try writer.push(UInt32(truncatingIfNeeded: u &+ 4 &- d))
            }
        }
        try writer.push(UInt32(truncatingIfNeeded: n))
        return writer.used
    }
}
