// Positive compile checks: a separate client module that imports the core
// and uses its public API. Compiled by Scripts/build-embedded.sh for every
// embedded triple (Embedded, WMO, -no-allocations) and by
// Scripts/compile-checks.sh for the host. Each negative case in
// ../Negative has a compiling counterpart here.

import FlatBuffersCore

/// A reader derived from caller bytes may be returned: its lifetime is
/// copied from the parameter.
@_lifetime(copy bytes)
public func makeReader(_ bytes: Span<UInt8>) -> BufferReader {
    BufferReader(bytes)
}

/// A reader over local storage is used only inside the storage's scope.
public func readLocalWord() -> UInt8 {
    var storage = InlineArray<8, UInt8>(repeating: 0)
    storage[4] = 0x2A
    let status: UInt8
    do throws(FlatBufferError) {
        let reader = BufferReader(storage.span)
        let word = try reader.readUInt32(at: 4)
        status = UInt8(truncatingIfNeeded: word)
    } catch {
        status = error.rawValue
    }
    // Mutation after the last use of the reader is allowed.
    storage[0] = 1
    return status
}

/// Every scalar width through the protocol, with typed throws mapped to
/// the numeric ABI code.
public func readAllWidths(_ bytes: Span<UInt8>) -> UInt8 {
    let reader = BufferReader(bytes)
    do throws(FlatBufferError) {
        _ = try reader.read(Bool.self, at: 0)
        _ = try reader.read(Int8.self, at: 0)
        _ = try reader.read(UInt8.self, at: 0)
        _ = try reader.readAligned(Int16.self, at: 0)
        _ = try reader.readAligned(UInt16.self, at: 0)
        _ = try reader.readAligned(Int32.self, at: 0)
        _ = try reader.readAligned(Float32.self, at: 0)
        _ = try reader.readAligned(Int64.self, at: 0)
        _ = try reader.readAligned(UInt64.self, at: 0)
        _ = try reader.readAligned(Float64.self, at: 0)
        return 0
    } catch {
        return error.rawValue
    }
}

/// File identifiers are built from numeric bytes, without `String`.
public func identifierMatches(_ bytes: Span<UInt8>) -> Bool {
    let expected = FileIdentifier(0x54, 0x45, 0x53, 0x54) // "TEST"
    guard bytes.count >= 8 else { return false }
    do throws(FlatBufferError) {
        let actual = try FileIdentifier(bytes.extracting(4 ..< 8))
        return actual == expected && Framing.sizePrefixed.prefixBytes == 4
    } catch {
        return false
    }
}
