/// State of a `FlatBufferBuilder` session (§4.1).
@usableFromInline
enum BuilderState: UInt8, BitwiseCopyable {
    /// Between objects: open a table or finish the message.
    case idle = 0
    /// A table is open: add fields, then `endTable`.
    case table = 1
    /// `finish` succeeded: only `finishedBytes()` and `reset()`.
    case finished = 2
    /// A mutating operation failed or `abandon()` was called: only `reset()`.
    case failed = 3
    /// A struct vector is being filled: append elements, then end it.
    case vector = 4
}

/// Progress of the one struct vector being filled (§4.3).
@usableFromInline
struct VectorProgress: BitwiseCopyable {
    /// Declared number of elements.
    @usableFromInline var count: Int
    /// Elements still to append.
    @usableFromInline var remaining: Int
    /// Element size (stride) in bytes.
    @usableFromInline var elementSize: Int

    @inlinable
    init() {
        count = 0
        remaining = 0
        elementSize = 0
    }
}

/// Builds one FlatBuffers message from the end of caller-owned storage.
///
/// `N` is the largest number of physical slots of one table (gaps and both
/// union slots included); it does not limit the number of tables in the
/// message. The builder costs the caller's storage plus `4 × N` bytes of
/// slot memory and a few counters; it never allocates.
///
/// Objects are built bottom-up: strings, vectors and child tables are
/// finished before the table that refers to them, and only one table (or
/// one struct vector) is open at a time.
///
/// Every operation validates its arguments, arithmetic and space before it
/// writes. Any error thrown by a mutating operation moves the builder to the
/// failed state: nothing is published until `reset()`.
public struct FlatBufferBuilder<let N: Int>: ~Copyable, ~Escapable {
    @usableFromInline var writer: BackwardWriter
    @usableFromInline var table: TableBuilder<N>
    @usableFromInline var vector: VectorProgress
    @usableFromInline var state: BuilderState

    /// Takes exclusive access to already initialised storage, for example
    /// `InlineArray<1024, UInt8>.mutableSpan`. The storage stays with its
    /// owner; old bytes outside the finished message are never published.
    ///
    /// Throws `arithmeticOverflow` when the capacity exceeds
    /// `FlatBufferLimits.maxMessageLength` and `vtableCapacityExceeded` when
    /// `N` is negative.
    @inlinable
    @_lifetime(copy storage)
    public init(_ storage: consuming MutableSpan<UInt8>) throws(FlatBufferError) {
        // Checked before `InlineArray<N, _>` exists: a negative count traps.
        guard N >= 0 else { throw .vtableCapacityExceeded }
        writer = try BackwardWriter(storage)
        table = TableBuilder()
        vector = VectorProgress()
        state = .idle
    }

    /// Starts a new message in the same storage, from any state. Forgets all
    /// metadata and every `Offset` of the previous session; old bytes are
    /// not erased. Not allowed while `finishedBytes()` is still borrowed.
    @inlinable
    @_lifetime(self: copy self)
    public mutating func reset() {
        writer.reset()
        table.clear()
        vector = VectorProgress()
        state = .idle
    }

    /// Marks the session as failed, for example when a binding detects an
    /// error after it started writing. Only `reset()` is allowed afterwards.
    @inlinable
    @_lifetime(self: copy self)
    public mutating func abandon() {
        state = .failed
    }

    /// Records the failure of a mutating operation and returns its error.
    @inlinable
    @_lifetime(self: copy self)
    mutating func fail(_ error: FlatBufferError) -> FlatBufferError {
        state = .failed
        return error
    }

    /// Throws `invalidState` unless the builder is in `expected`.
    @inlinable
    func require(_ expected: BuilderState) throws(FlatBufferError) {
        guard state == expected else { throw .invalidState }
    }
}
