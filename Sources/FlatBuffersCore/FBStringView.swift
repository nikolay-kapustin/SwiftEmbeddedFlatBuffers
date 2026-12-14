// Strings: `[n: U32][n bytes][00]` (specification §2.2, §3.4).

/// Marker kind of a string: `Offset<StringRef>` on the write side,
/// `VectorReader<StringRef>` for `[string]`.
public enum StringRef {}

/// A borrowed string of a message: the `n` bytes after its length word,
/// without the terminating NUL. Never copied, never converted to `String`.
///
/// Reading checks the length and the terminator only. The content may
/// contain zero bytes; `validatedUTF8()` (and the verifier) check that it
/// is well-formed UTF-8.
public struct FBStringView: ~Escapable {
    /// The string bytes, terminator excluded. `count` is the length in bytes.
    public let utf8: Span<UInt8>

    @inlinable
    @_lifetime(copy utf8)
    init(utf8: Span<UInt8>) {
        self.utf8 = utf8
    }

    /// Length in bytes (not in characters), terminator excluded.
    @inlinable public var count: Int { utf8.count }

    @inlinable public var isEmpty: Bool { utf8.isEmpty }

    /// The byte at `index`; `indexOutOfRange` outside `0 ..< count`.
    @inlinable
    public func byte(at index: Int) throws(FlatBufferError) -> UInt8 {
        guard index >= 0, index < utf8.count else { throw .indexOutOfRange }
        return utf8[index]
    }

    /// The bytes after checking that they are well-formed UTF-8
    /// (`invalidUTF8` otherwise). O(n), no copy.
    @inlinable
    @_lifetime(copy self)
    public func validatedUTF8() throws(FlatBufferError) -> Span<UInt8> {
        try validateUTF8(utf8, from: 0, count: utf8.count)
        return utf8
    }

    /// True when the string bytes equal `other` byte for byte.
    @inlinable
    public func elementsEqual(_ other: Span<UInt8>) -> Bool {
        guard other.count == utf8.count else { return false }
        var i = 0
        while i < other.count {
            guard other[i] == utf8[i] else { return false }
            i &+= 1
        }
        return true
    }
}

/// The string whose length word is at `q` in `bytes`.
///
/// Errors: `outOfBounds` (length word, or `n + 1` bytes beyond the
/// message), `invalidAlignment` (`q` not a multiple of 4),
/// `missingTerminator` (byte `q + 4 + n` is not zero).
@inlinable
@_lifetime(copy bytes)
func stringView(in bytes: Span<UInt8>, at q: Int) throws(FlatBufferError) -> FBStringView {
    let length = bytes.count
    let data = try checkedEnd(at: q, width: 4, limit: length)
    try checkAlignment(q, 4)
    let n = loadLittleEndian(UInt32.self, from: bytes, at: q)
    // n bytes and the terminator: n < length − data, compared in UInt32
    // before any narrowing (length < 2³¹).
    guard n < UInt32(truncatingIfNeeded: length &- data) else { throw .outOfBounds }
    let count = Int(truncatingIfNeeded: n)
    guard bytes[data &+ count] == 0 else { throw .missingTerminator }
    return FBStringView(utf8: bytes.extracting(data ..< data &+ count))
}

extension TableReader {
    /// String field, or `nil` when absent. An empty string is a present,
    /// empty view. Content is not UTF-8 checked here (`validatedUTF8()`).
    @inlinable
    @_lifetime(copy self)
    public func string(slot: Int) throws(FlatBufferError) -> FBStringView? {
        guard let target = try referenceTarget(slot: slot) else { return nil }
        return try stringView(in: bytes, at: target)
    }

    /// String of a `required` field: `missingRequiredField` when absent.
    @inlinable
    @_lifetime(copy self)
    public func requiredString(slot: Int) throws(FlatBufferError) -> FBStringView {
        guard let target = try referenceTarget(slot: slot) else {
            throw .missingRequiredField
        }
        return try stringView(in: bytes, at: target)
    }
}
