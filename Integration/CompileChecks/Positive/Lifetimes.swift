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

// MARK: - Stage 2: root, tables, fields

/// A root table may be returned from a function that borrows the input:
/// its lifetime is copied from `bytes`, as a generated `root(from:)` does.
@_lifetime(copy bytes)
public func sampleRoot(_ bytes: Span<UInt8>) throws(FlatBufferError) -> TableReader {
    try BufferReader(bytes).root(
        framing: .plain, identifier: FileIdentifier(0x54, 0x45, 0x53, 0x54))
}

/// A child table derived from a root keeps the same dependency on `bytes`.
@_lifetime(copy bytes)
public func firstChild(_ bytes: Span<UInt8>, slot: Int) throws(FlatBufferError) -> TableReader? {
    let root = try BufferReader(bytes).root(framing: .sizePrefixed, identifier: nil)
    return try root.table(slot: slot)
}

/// Chain root → child → grandchild → scalar; the scalar outlives the readers.
public func chainValue(_ bytes: Span<UInt8>) -> UInt16 {
    do throws(FlatBufferError) {
        let root = try BufferReader(bytes).root()
        guard let child = try root.table(slot: 13) else { return 0 }
        let grandchild = try child.requiredTable(slot: 13)
        return try grandchild.uint16(slot: 4, default: 7)
    } catch {
        return UInt16(error.rawValue)
    }
}

/// Every scalar accessor and its optional variant, through a wrapper type
/// shaped like a generated binding (`~Escapable`, holds a `TableReader`).
public struct FieldsView: ~Escapable {
    public let table: TableReader

    @_lifetime(copy table)
    public init(_ table: TableReader) { self.table = table }

    public func checksum() throws(FlatBufferError) -> UInt32 {
        var sum: UInt32 = 0
        if try table.bool(slot: 0) { sum &+= 1 }
        sum &+= UInt32(truncatingIfNeeded: try table.int8(slot: 1, default: -1))
        sum &+= UInt32(try table.uint8(slot: 2))
        sum &+= UInt32(truncatingIfNeeded: try table.int16(slot: 3))
        sum &+= UInt32(try table.uint16(slot: 4))
        sum &+= UInt32(bitPattern: try table.int32(slot: 5, default: 7))
        sum &+= try table.uint32(slot: 6)
        sum &+= UInt32(truncatingIfNeeded: try table.int64(slot: 7))
        sum &+= UInt32(truncatingIfNeeded: try table.uint64(slot: 8))
        sum &+= try table.float32(slot: 9).bitPattern
        sum &+= UInt32(truncatingIfNeeded: try table.float64(slot: 10).bitPattern)
        if try table.optionalBool(slot: 0) != nil { sum &+= 1 }
        if try table.optionalInt8(slot: 1) != nil { sum &+= 1 }
        if try table.optionalUInt8(slot: 2) != nil { sum &+= 1 }
        if try table.optionalInt16(slot: 3) != nil { sum &+= 1 }
        if try table.optionalUInt16(slot: 4) != nil { sum &+= 1 }
        if try table.optionalInt32(slot: 5) != nil { sum &+= 1 }
        if try table.optionalUInt32(slot: 6) != nil { sum &+= 1 }
        if try table.optionalInt64(slot: 7) != nil { sum &+= 1 }
        if try table.optionalUInt64(slot: 8) != nil { sum &+= 1 }
        if try table.optionalFloat32(slot: 9) != nil { sum &+= 1 }
        if try table.optionalFloat64(slot: 10) != nil { sum &+= 1 }
        if try table.has(slot: 11) { sum &+= 1 }
        return sum
    }
}
