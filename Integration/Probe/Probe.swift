// Stage-1 smoke probe shared by Wasm, Cortex-M0 and RV32 images.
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
        return value &+ 1
    } catch {
        return 0x8000_0000 | UInt32(error.rawValue)
    }
}
