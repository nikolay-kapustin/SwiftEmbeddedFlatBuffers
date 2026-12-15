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
}
