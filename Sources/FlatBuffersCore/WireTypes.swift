/// Forward reference, measured from the address of the word that holds it.
/// Vector and string lengths share this width but store a count.
public typealias UOffsetT = UInt32

/// First word of a table: `vtable = table − soffset`. May be negative when
/// the vtable is shared and lies after the table.
public typealias SOffsetT = Int32

/// vtable length, object length, or field offset from the table start.
/// A zero slot means "field absent".
public typealias VOffsetT = UInt16

/// Message framing, chosen by the transport contract; never guessed from bytes.
public enum Framing: UInt8, Sendable, BitwiseCopyable {
    /// `[root U32][ID?]…`
    case plain = 0
    /// `[size U32][root U32][ID?]…`, where size excludes its own four bytes.
    case sizePrefixed = 1

    /// Bytes occupied by the size prefix: 0 or 4.
    @inlinable
    public var prefixBytes: Int {
        switch self {
        case .plain: 0
        case .sizePrefixed: 4
        }
    }
}

/// Four schema bytes stored after the root offset, without a NUL terminator.
/// It identifies the schema; it is not a version number.
public struct FileIdentifier: Sendable, BitwiseCopyable {
    /// Width of an identifier on the wire.
    public static let byteCount = 4

    public var bytes: InlineArray<4, UInt8>

    /// Builds an identifier from four numeric bytes, e.g. `0x54, 0x45, 0x53, 0x54` for `"TEST"`.
    @inlinable
    public init(_ b0: UInt8, _ b1: UInt8, _ b2: UInt8, _ b3: UInt8) {
        // An array literal would go through an allocating array in Embedded.
        var value = InlineArray<4, UInt8>(repeating: 0)
        value[0] = b0
        value[1] = b1
        value[2] = b2
        value[3] = b3
        bytes = value
    }

    /// Copies the identifier from exactly four bytes.
    @inlinable
    public init(_ source: Span<UInt8>) throws(FlatBufferError) {
        guard source.count == FileIdentifier.byteCount else {
            throw .invalidFileIdentifier
        }
        self.init(source[0], source[1], source[2], source[3])
    }

    @inlinable
    public static func == (lhs: FileIdentifier, rhs: FileIdentifier) -> Bool {
        lhs.bytes[0] == rhs.bytes[0] && lhs.bytes[1] == rhs.bytes[1]
            && lhs.bytes[2] == rhs.bytes[2] && lhs.bytes[3] == rhs.bytes[3]
    }
}

extension FileIdentifier: Equatable {}

/// Format-wide limits shared by every target, including 32-bit MCUs and JS.
public enum FlatBufferLimits {
    /// Largest message length `L`: `L < 2³¹` on every profile, hosts included.
    public static let maxMessageLength = Int(Int32.max)

    /// Largest number of physical slots in one vtable: `4 + 2 × n ≤ 65535`.
    public static let maxVTableSlots = 32765
}
