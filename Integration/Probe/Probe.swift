// Smoke probe shared by Wasm, Cortex-M0 and RV32 images (stages 1–2).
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
