// Range and arithmetic checks performed BEFORE indexing, slicing or narrowing.
// Nothing here can trap on any input value.

/// Validates `p ..< p + width` inside `0 ..< limit` and returns `p + width`.
/// Checks `0 ≤ p ≤ limit`, then `0 ≤ width ≤ limit − p`; only then adds.
@inlinable @inline(__always)
func checkedEnd(at p: Int, width: Int, limit: Int) throws(FlatBufferError) -> Int {
    guard p >= 0, p <= limit, width >= 0, width <= limit &- p else {
        throw .outOfBounds
    }
    return p &+ width
}

/// Validates that `alignment` is a positive power of two and that the
/// message-relative position `p` is a multiple of it.
@inlinable @inline(__always)
func checkAlignment(_ p: Int, _ alignment: Int) throws(FlatBufferError) {
    guard alignment > 0, alignment & (alignment &- 1) == 0, p >= 0,
          p & (alignment &- 1) == 0 else {
        throw .invalidAlignment
    }
}

/// Validates that `alignment` is a positive power of two.
@inlinable @inline(__always)
func checkPowerOfTwo(_ alignment: Int) throws(FlatBufferError) {
    guard alignment > 0, alignment & (alignment &- 1) == 0 else {
        throw .invalidAlignment
    }
}

/// Exact conversion of an untrusted wire `UInt32` into an index.
/// Values `≥ 2³¹` are rejected on every target, keeping 32-bit and 64-bit
/// behaviour identical. (No `Int64` widening: see LittleEndian.swift on why
/// 64-bit conversions are avoided on 32-bit Embedded targets.)
@inlinable @inline(__always)
func exactIndex(_ value: UInt32) throws(FlatBufferError) -> Int {
    guard value <= 0x7FFF_FFFF else { throw .arithmeticOverflow }
    return Int(truncatingIfNeeded: value)
}

/// `a + b` for non-negative indices, failing instead of trapping.
@inlinable @inline(__always)
func checkedAdd(_ a: Int, _ b: Int) throws(FlatBufferError) -> Int {
    let (sum, overflow) = a.addingReportingOverflow(b)
    guard !overflow else { throw .arithmeticOverflow }
    return sum
}

/// `a × b` for non-negative indices, failing instead of trapping.
@inlinable @inline(__always)
func checkedMultiply(_ a: Int, _ b: Int) throws(FlatBufferError) -> Int {
    let (product, overflow) = a.multipliedReportingOverflow(by: b)
    guard !overflow else { throw .arithmeticOverflow }
    return product
}
