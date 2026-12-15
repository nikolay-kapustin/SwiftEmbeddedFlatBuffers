// Smoke probe shared by Wasm, Cortex-M0 and RV32 images (stages 1–5;
// stage 5 is in TelemetryProbe.swift).
// A separate module that imports the embedded core and calls its public API.
// The startup code passes 41 and expects 42; any other value is a failure.

import FlatBuffersCore

/// Writes `input` little-endian at the odd index 1 and a `UInt64` at the odd
/// index 5 of local storage, reads both back through `BufferReader` (byte-wise
/// loads at unaligned physical addresses) and returns `input + 1`.
/// On failure returns `0x8000_0000 | code` (FlatBufferError) or `0xFFFF_FFxx`.
@_cdecl("fb_probe")
public func fbProbe(_ input: UInt32) -> UInt32 {
    var storage = InlineArray<16, UInt8>(repeating: 0)
    storage[1] = UInt8(truncatingIfNeeded: input)
    storage[2] = UInt8(truncatingIfNeeded: input &>> 8)
    storage[3] = UInt8(truncatingIfNeeded: input &>> 16)
    storage[4] = UInt8(truncatingIfNeeded: input &>> 24)
    var i = 0
    while i < 8 {
        storage[5 &+ i] = UInt8(truncatingIfNeeded: 8 &- i) // 08 07 … 01
        i &+= 1
    }
    do throws(FlatBufferError) {
        let reader = BufferReader(storage.span)
        let value = try reader.read(UInt32.self, at: 1)
        let wide = try reader.read(UInt64.self, at: 5)
        guard wide == 0x0102_0304_0506_0708 else { return 0xFFFF_FF01 }
        let float = try reader.read(Float64.self, at: 5)
        guard float.bitPattern == 0x0102_0304_0506_0708 else { return 0xFFFF_FF02 }
        do throws(FlatBufferError) {
            _ = try reader.read(UInt64.self, at: 9) // one byte past the end
            return 0xFFFF_FF03
        } catch {
            guard error == .outOfBounds else { return 0xFFFF_FF04 }
        }
        let id = FileIdentifier(0x54, 0x45, 0x53, 0x54)
        guard id != FileIdentifier(0x54, 0x45, 0x53, 0x55) else { return 0xFFFF_FF05 }
        guard try sampleValue() == 42 else { return 0xFFFF_FF06 }
        guard try builtSample() == 42 else { return 0xFFFF_FF07 }
        // Memory budget: an offset is 4 bytes on every target.
        guard MemoryLayout<Offset<SampleKind>>.size == 4,
              MemoryLayout<Offset<SampleKind>>.stride == 4 else { return 0xFFFF_FF08 }
        guard try collectionsProbe() else { return 0xFFFF_FF09 }
        return value &+ 1
    } catch {
        return 0x8000_0000 | UInt32(error.rawValue)
    }
}

/// Stores `word` little-endian at `p`.
private func put(_ storage: inout InlineArray<32, UInt8>, _ p: Int, _ word: UInt32) {
    storage[p] = UInt8(truncatingIfNeeded: word)
    storage[p &+ 1] = UInt8(truncatingIfNeeded: word &>> 8)
    storage[p &+ 2] = UInt8(truncatingIfNeeded: word &>> 16)
    storage[p &+ 3] = UInt8(truncatingIfNeeded: word &>> 24)
}

/// Builds the 24-byte §4.5 sample at the odd physical offset 1 of local
/// storage, then reads it through root → vtable → field with the "TEST"
/// identifier. Also checks that a wrong identifier and a truncated frame
/// fail with their exact errors. Returns the field value (42).
private func sampleValue() throws(FlatBufferError) -> UInt16 {
    var storage = InlineArray<32, UInt8>(repeating: 0)
    let base = 1
    put(&storage, base &+ 0, 0x0000_0010)   // root T = 16
    put(&storage, base &+ 4, 0x5453_4554)   // "TEST"
    put(&storage, base &+ 8, 0x0006_0000)   // pad, vBytes = 6
    put(&storage, base &+ 12, 0x0006_0008)  // objectBytes = 8, slot 0 = 6
    put(&storage, base &+ 16, 0x0000_0006)  // soffset 6 → V = 10
    put(&storage, base &+ 20, 0x002A_0000)  // pad, UInt16 42 at T + 6
    let whole = storage.span
    let message = whole.extracting(base ..< base &+ 24)
    let reader = BufferReader(message)
    let table = try reader.root(framing: .plain, identifier: FileIdentifier(0x54, 0x45, 0x53, 0x54))
    let value = try table.uint16(slot: 0, default: 0)
    guard try table.optionalUInt16(slot: 1) == nil else { return 0 }

    do throws(FlatBufferError) {
        _ = try reader.root(framing: .plain, identifier: FileIdentifier(0x54, 0x45, 0x53, 0x55))
        return 0
    } catch {
        guard error == .invalidFileIdentifier else { return 0 }
    }
    do throws(FlatBufferError) {
        _ = try BufferReader(whole.extracting(base ..< base &+ 23)).root()
        return 0
    } catch {
        guard error == .outOfBounds else { return 0 }
    }
    return value
}

private enum SampleKind {}

/// Builds the §4.5 sample with `FlatBufferBuilder` in storage whose capacity
/// starts at the odd physical index 1, compares it byte for byte with the
/// hand-made reference, checks that the free left part and the guard byte
/// are untouched, reads the value back, and checks that one byte less of
/// capacity fails with `bufferTooSmall` and publishes nothing.
private func builtSample() throws(FlatBufferError) -> UInt16 {
    var reference = InlineArray<32, UInt8>(repeating: 0)
    put(&reference, 0, 0x0000_0010)
    put(&reference, 4, 0x5453_4554)
    put(&reference, 8, 0x0006_0000)
    put(&reference, 12, 0x0006_0008)
    put(&reference, 16, 0x0000_0006)
    put(&reference, 20, 0x002A_0000)
    let id = FileIdentifier(0x54, 0x45, 0x53, 0x54)

    var storage = InlineArray<42, UInt8>(repeating: 0xEE)
    var value: UInt16 = 0
    do {
        // Capacity 40 at physical 1 ..< 41; index 41 is a guard byte.
        // Swift 6.4.3 offers no public consuming sub-range of a MutableSpan:
        // `extracting` is deprecated in favour of `_mutatingExtracting`.
        var whole = storage.mutableSpan
        var builder = try FlatBufferBuilder<1>(whole._mutatingExtracting(1 ..< 41))
        try builder.startTable(fieldCount: 1)
        try builder.add(slot: 0, value: UInt16(42), default: 0)
        let root = try builder.endTable(as: SampleKind.self)
        try builder.finish(root: root, identifier: id)
        let bytes = try builder.finishedBytes()
        guard bytes.count == 24 else { return 0 }
        var i = 0
        while i < 24 {
            guard bytes[i] == reference[i] else { return 0 }
            i &+= 1
        }
        let table = try BufferReader(bytes).root(identifier: id)
        value = try table.uint16(slot: 0)
    }
    // Message at physical 17 ..< 41: everything outside is untouched.
    var j = 0
    while j < 17 {
        guard storage[j] == 0xEE else { return 0 }
        j &+= 1
    }
    guard storage[41] == 0xEE else { return 0 }

    do {
        var whole = storage.mutableSpan
        var builder = try FlatBufferBuilder<1>(whole._mutatingExtracting(1 ..< 24))
        do throws(FlatBufferError) {
            try builder.startTable(fieldCount: 1)
            try builder.add(slot: 0, value: UInt16(42), default: 0)
            let root = try builder.endTable(as: SampleKind.self)
            try builder.finish(root: root, identifier: id)
            return 0
        } catch {
            guard error == .bufferTooSmall else { return 0 }
        }
        do throws(FlatBufferError) {
            _ = try builder.finishedBytes()
            return 0
        } catch {
            guard error == .invalidState else { return 0 }
        }
    }
    return value
}

// MARK: - Stage 4: strings, vectors, structs

private enum PointKind {}
private enum ShapeKind {}
private enum BlobKind {}

/// `struct Point { x:int; y:int; tag:ushort; }`: 0, 4, 8; size 12, align 4.
private func writePoint(
    _ p: inout StructBuffer<12>, x: Int32, y: Int32, tag: UInt16
) throws(FlatBufferError) {
    p.clear()
    try p.store(x, at: 0)
    try p.store(y, at: 4)
    try p.store(tag, at: 8)
}

/// Builds a table with a string (inner NUL, 2-byte UTF-8), an 8-byte
/// scalar vector, a struct vector filled through one reused buffer, a
/// string vector and an inline struct, in storage starting at physical
/// index 1, then reads everything back.
private func collectionsProbe() throws(FlatBufferError) -> Bool {
    var storage = InlineArray<257, UInt8>(repeating: 0xEE)
    var text = InlineArray<4, UInt8>(repeating: 0)
    text[0] = 0xCE  // "γ"
    text[1] = 0xB3
    text[2] = 0x00  // inner NUL
    text[3] = 0x61  // "a"
    var wide = InlineArray<2, UInt64>(repeating: .max)
    wide[0] = 0x0102_0304_0506_0708
    do {
        var whole = storage.mutableSpan
        var b = try FlatBufferBuilder<5>(whole._mutatingExtracting(1 ..< 257))
        let s = try b.createString(text.span)
        let v = try b.createVector(wide.span)
        var point = try StructBuffer<12>()
        try b.startStructVector(count: 2, size: 12, alignment: 4)
        try writePoint(&point, x: 3, y: -3, tag: 2)   // last element first
        try b.appendStruct(&point)
        try writePoint(&point, x: 1, y: -1, tag: 1)
        try b.appendStruct(&point)
        let path = try b.endStructVector(as: PointKind.self)
        let labels = try b.createStringVector(InlineArray<2, Offset<StringRef>>(repeating: s).span)
        try writePoint(&point, x: 7, y: 8, tag: 9)
        try b.startTable(fieldCount: 5)
        try b.addOffset(slot: 0, target: s)
        try b.addOffset(slot: 1, target: v)
        try b.addOffset(slot: 2, target: path)
        try b.addOffset(slot: 3, target: labels)
        try b.addStruct(slot: 4, buffer: &point, alignment: 4)
        try b.finish(root: try b.endTable(as: ShapeKind.self))

        let root = try BufferReader(try b.finishedBytes()).root()
        guard let name = try root.string(slot: 0),
              let numbers = try root.vector(of: UInt64.self, slot: 1),
              let points = try root.structVector(of: PointKind.self, slot: 2, size: 12, alignment: 4),
              let strings = try root.stringVector(slot: 3),
              let origin = try root.structField(slot: 4, size: 12, alignment: 4)
        else { return false }
        guard name.count == 4, try name.validatedUTF8().count == 4, try name.byte(at: 2) == 0,
              name.elementsEqual(text.span) else { return false }
        guard numbers.count == 2, try numbers.element(at: 0) == 0x0102_0304_0506_0708,
              try numbers.element(at: 1) == .max else { return false }
        guard points.count == 2, try points.structElement(at: 0).scalar(Int32.self, at: 0) == 1,
              try points.structElement(at: 1).scalar(Int32.self, at: 4) == -3,
              try points.structElement(at: 1).scalar(UInt16.self, at: 8) == 2 else { return false }
        guard strings.count == 2, try strings.string(at: 1).count == 4 else { return false }
        guard try origin.scalar(UInt16.self, at: 8) == 9 else { return false }
        do throws(FlatBufferError) {
            _ = try numbers.element(at: 2)
            return false
        } catch {
            guard error == .indexOutOfRange else { return false }
        }
    }
    return storage[0] == 0xEE
}

/// Large fixed array: `struct Blob { data:[ubyte:508]; sum:uint; }` (size
/// 512, align 4) as a table field and as a 2-element vector built through
/// one reused 512-byte buffer. Measured separately for the stack budget.
/// Returns `input + 1`, `0x8000_0000 | code` or `0xFFFF_FF2x`.
@_cdecl("fb_probe_large_struct")
public func fbProbeLargeStruct(_ input: UInt32) -> UInt32 {
    var storage = InlineArray<1664, UInt8>(repeating: 0)
    do throws(FlatBufferError) {
        var builder = try FlatBufferBuilder<2>(storage.mutableSpan)
        var blob = try StructBuffer<512>()
        try builder.startStructVector(count: 2, size: 512, alignment: 4)
        var element = 2
        while element > 0 {
            element &-= 1
            try fillBlob(&blob, seed: element)
            try builder.appendStruct(&blob)
        }
        let blobs = try builder.endStructVector(as: BlobKind.self)
        try fillBlob(&blob, seed: 5)
        try builder.startTable(fieldCount: 2)
        try builder.addOffset(slot: 0, target: blobs)
        try builder.addStruct(slot: 1, buffer: &blob, alignment: 4)
        try builder.finish(root: try builder.endTable(as: BlobKind.self))

        let root = try BufferReader(try builder.finishedBytes()).root()
        guard let vector = try root.structVector(of: BlobKind.self, slot: 0, size: 512, alignment: 4),
              let field = try root.structField(slot: 1, size: 512, alignment: 4)
        else { return 0xFFFF_FF20 }
        guard vector.count == 2 else { return 0xFFFF_FF21 }
        guard try blobSum(try vector.structElement(at: 0)) == expectedSum(seed: 0),
              try blobSum(try vector.structElement(at: 1)) == expectedSum(seed: 1),
              try blobSum(field) == expectedSum(seed: 5) else { return 0xFFFF_FF22 }
        return input &+ 1
    } catch {
        return 0x8000_0000 | UInt32(error.rawValue)
    }
}

private func blobByte(_ i: Int, seed: Int) -> UInt8 {
    UInt8(truncatingIfNeeded: i &* 7 &+ seed)
}

private func expectedSum(seed: Int) -> UInt32 {
    var sum: UInt32 = 0
    var i = 0
    while i < 508 {
        sum &+= UInt32(blobByte(i, seed: seed))
        i &+= 1
    }
    return sum
}

private func fillBlob(_ blob: inout StructBuffer<512>, seed: Int) throws(FlatBufferError) {
    blob.clear()
    var i = 0
    while i < 508 {
        try blob.store(blobByte(i, seed: seed), at: i)
        i &+= 1
    }
    try blob.store(expectedSum(seed: seed), at: 508)
}

/// Sum of the data bytes, which must equal the stored `sum` field.
private func blobSum(_ view: StructView) throws(FlatBufferError) -> UInt32 {
    var sum: UInt32 = 0
    var i = 0
    while i < 508 {
        sum &+= UInt32(try view.scalar(UInt8.self, at: i))
        i &+= 1
    }
    guard sum == (try view.scalar(UInt32.self, at: 508)) else { return 0 }
    return sum
}
