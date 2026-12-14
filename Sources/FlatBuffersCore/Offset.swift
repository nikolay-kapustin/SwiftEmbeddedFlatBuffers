/// A finished object of kind `Kind` inside one `FlatBufferBuilder` session.
///
/// Stores the object's distance from the end of the builder storage
/// (`used` right after the object was written), so it stays valid while the
/// message grows to the left. `Kind` is a marker type without data, for
/// example a generated `TemperatureSensorKind`: it keeps references to
/// different object types apart at compile time.
///
/// There is no public initializer: an offset only comes from the builder.
/// It is valid in the same builder until `reset`; equal distances from
/// different sessions cannot be told apart, so passing an offset to the
/// right builder is the caller's precondition. The builder re-checks the
/// range on every use.
@frozen
public struct Offset<Kind>: Sendable, BitwiseCopyable {
    /// Distance from the end of the storage to the object's first byte.
    @usableFromInline let distance: UInt32

    @inlinable
    init(distance: Int) {
        // Callers pass a `used` value of the writer: 0 < distance ≤ Int32.max.
        self.distance = UInt32(truncatingIfNeeded: distance)
    }

    /// `distance` as an index-width integer.
    @inlinable var position: Int { Int(truncatingIfNeeded: distance) }
}

extension Offset: Equatable {
    @inlinable
    public static func == (lhs: Offset, rhs: Offset) -> Bool {
        lhs.distance == rhs.distance
    }
}
