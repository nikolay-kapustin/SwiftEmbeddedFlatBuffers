// Smoke probe shared by Wasm, Cortex-M0 and RV32 images (stages 1–3).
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
