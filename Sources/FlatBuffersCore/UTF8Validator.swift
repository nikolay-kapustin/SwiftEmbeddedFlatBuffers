// Well-formed UTF-8 (Unicode §3.9, Table 3-7), checked byte by byte in
// O(n) without tables or allocation.
//
//   00..7F
//   C2..DF  80..BF
//   E0      A0..BF  80..BF
//   E1..EC  80..BF  80..BF
//   ED      80..9F  80..BF          (no surrogates D800..DFFF)
//   EE..EF  80..BF  80..BF
//   F0      90..BF  80..BF  80..BF
//   F1..F3  80..BF  80..BF  80..BF
//   F4      80..8F  80..BF  80..BF  (nothing above U+10FFFF)
//
// C0, C1 and F5..FF never occur; overlong forms, truncated sequences,
// stray continuation bytes, surrogates and values above U+10FFFF are
// rejected. U+0000 (a zero byte) is valid.

/// Throws `invalidUTF8` unless `bytes[start ..< start + count]` is
/// well-formed UTF-8. Precondition: the range lies inside `bytes`.
@inlinable
func validateUTF8(_ bytes: Span<UInt8>, from start: Int, count: Int) throws(FlatBufferError) {
    let end = start &+ count
    var i = start
    while i < end {
        let lead = bytes[i]
        if lead < 0x80 {
            i &+= 1
            continue
        }
        var tail = 0
        var low: UInt8 = 0x80
        var high: UInt8 = 0xBF
        switch lead {
        case 0xC2 ... 0xDF: tail = 1
        case 0xE0: tail = 2; low = 0xA0
        case 0xE1 ... 0xEC, 0xEE ... 0xEF: tail = 2
        case 0xED: tail = 2; high = 0x9F
        case 0xF0: tail = 3; low = 0x90
        case 0xF1 ... 0xF3: tail = 3
        case 0xF4: tail = 3; high = 0x8F
        default: throw .invalidUTF8
        }
        guard tail < end &- i else { throw .invalidUTF8 }  // truncated
        let second = bytes[i &+ 1]
        guard second >= low, second <= high else { throw .invalidUTF8 }
        var k = 2
        while k <= tail {
            guard bytes[i &+ k] & 0xC0 == 0x80 else { throw .invalidUTF8 }
            k &+= 1
        }
        i &+= tail &+ 1
    }
}

/// True when `bytes` is well-formed UTF-8 (see `validateUTF8`).
@inlinable
public func isValidUTF8(_ bytes: Span<UInt8>) -> Bool {
    do throws(FlatBufferError) {
        try validateUTF8(bytes, from: 0, count: bytes.count)
        return true
    } catch {
        return false
    }
}
