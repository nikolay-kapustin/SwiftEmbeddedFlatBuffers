/// A FlatBuffers scalar: `bool`, `byte`…`ulong`, `float`, `double`.
///
/// The wire form is the little-endian image of `WireBits`. Conversions use
/// bit patterns only (no arithmetic conversion), so `−0`, NaN payloads and
/// subnormals survive unchanged. Only the conformances declared by this
/// module are part of the format; do not conform other types.
public protocol FlatBufferScalar: BitwiseCopyable, Sendable {
    /// Unsigned integer with the wire width of the scalar.
    associatedtype WireBits: FixedWidthInteger & UnsignedInteger & BitwiseCopyable

    /// Rebuilds the value from its wire bits.
    init(wireBits: WireBits)

    /// The value's wire bits.
    var wireBits: WireBits { get }
}

extension FlatBufferScalar {
    /// Width in bytes on the wire; also the natural alignment.
    @inlinable @inline(__always)
    public static var byteWidth: Int { WireBits.bitWidth &>> 3 }
}

extension Bool: FlatBufferScalar {
    /// Any non-zero byte reads as `true`.
    @inlinable @inline(__always)
    public init(wireBits: UInt8) { self = wireBits != 0 }
    /// Writes 0 or 1.
    @inlinable @inline(__always)
    public var wireBits: UInt8 { self ? 1 : 0 }
}

extension UInt8: FlatBufferScalar {
    @inlinable @inline(__always) public init(wireBits: UInt8) { self = wireBits }
    @inlinable @inline(__always) public var wireBits: UInt8 { self }
}

extension Int8: FlatBufferScalar {
    @inlinable @inline(__always) public init(wireBits: UInt8) { self.init(bitPattern: wireBits) }
    @inlinable @inline(__always) public var wireBits: UInt8 { UInt8(bitPattern: self) }
}

extension UInt16: FlatBufferScalar {
    @inlinable @inline(__always) public init(wireBits: UInt16) { self = wireBits }
    @inlinable @inline(__always) public var wireBits: UInt16 { self }
}

extension Int16: FlatBufferScalar {
    @inlinable @inline(__always) public init(wireBits: UInt16) { self.init(bitPattern: wireBits) }
    @inlinable @inline(__always) public var wireBits: UInt16 { UInt16(bitPattern: self) }
}

extension UInt32: FlatBufferScalar {
    @inlinable @inline(__always) public init(wireBits: UInt32) { self = wireBits }
    @inlinable @inline(__always) public var wireBits: UInt32 { self }
}

extension Int32: FlatBufferScalar {
    @inlinable @inline(__always) public init(wireBits: UInt32) { self.init(bitPattern: wireBits) }
    @inlinable @inline(__always) public var wireBits: UInt32 { UInt32(bitPattern: self) }
}

extension UInt64: FlatBufferScalar {
    @inlinable @inline(__always) public init(wireBits: UInt64) { self = wireBits }
    @inlinable @inline(__always) public var wireBits: UInt64 { self }
}

extension Int64: FlatBufferScalar {
    @inlinable @inline(__always) public init(wireBits: UInt64) { self.init(bitPattern: wireBits) }
    @inlinable @inline(__always) public var wireBits: UInt64 { UInt64(bitPattern: self) }
}

extension Float32: FlatBufferScalar {
    @inlinable @inline(__always) public init(wireBits: UInt32) { self.init(bitPattern: wireBits) }
    @inlinable @inline(__always) public var wireBits: UInt32 { bitPattern }
}

extension Float64: FlatBufferScalar {
    @inlinable @inline(__always) public init(wireBits: UInt64) { self.init(bitPattern: wireBits) }
    @inlinable @inline(__always) public var wireBits: UInt64 { bitPattern }
}

// MARK: - Byte-wise little-endian access
//
// Embedded Swift on 32-bit targets (armv6m, riscv32, wasm32), Swift 6.4.3:
// any heterogeneous conversion or shift on a 64-bit integer — `UInt64(x)`,
// `UInt64(truncatingIfNeeded: x)` from a narrower type, `v &<< someInt` —
// is lowered through the generic `BinaryInteger.words` path, which
// allocates and is rejected by `-no-allocations`. Only same-type shifts,
// `init(_truncatingBits: UInt)` and narrowing truncation are used here.

/// Loads `T` from `bytes[p ..< p + T.byteWidth]` one byte at a time.
/// Precondition (checked by every caller): the range is inside `bytes`.
/// Never dereferences a typed pointer, so any physical base address works,
/// including Cortex-M0 which faults on unaligned word loads.
@inlinable @inline(__always)
func loadLittleEndian<T: FlatBufferScalar>(
    _: T.Type, from bytes: Span<UInt8>, at p: Int
) -> T {
    var bits: T.WireBits = 0
    var i = 0
    while i < T.byteWidth {
        let byte = T.WireBits(_truncatingBits: UInt(bytes[p &+ i]))
        let shift = T.WireBits(_truncatingBits: UInt(bitPattern: i &<< 3))
        bits |= byte &<< shift
        i &+= 1
    }
    return T(wireBits: bits)
}

/// Stores `value` into `bytes[p ..< p + T.byteWidth]` one byte at a time.
/// Precondition (checked by every caller): the range is inside `bytes`.
@inlinable @inline(__always)
func storeLittleEndian<T: FlatBufferScalar>(
    _ value: T, into bytes: inout MutableSpan<UInt8>, at p: Int
) {
    let bits = value.wireBits
    var i = 0
    while i < T.byteWidth {
        let shift = T.WireBits(_truncatingBits: UInt(bitPattern: i &<< 3))
        bytes[p &+ i] = UInt8(truncatingIfNeeded: bits &>> shift)
        i &+= 1
    }
}
