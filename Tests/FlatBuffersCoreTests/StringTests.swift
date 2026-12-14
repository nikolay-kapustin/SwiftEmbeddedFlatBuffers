import Testing
@testable import FlatBuffersCore

// Strings: reading, corruption, UTF-8 validation and writing (§3.4, §4.3).

/// A message `[root][vtable 06 00 08 00 06 00][pad][table: s, ref]` whose
/// slot 0 references a string block appended at the end, 4-aligned.
/// `block` is everything from the string's length word on.
func stringMessage(_ block: [UInt8]) -> [UInt8] {
    var image = HandTable(slots: [4], objectBytes: 8).image
    let word = Int(image.u32(at: 0)) + 4  // P = T + 4
    let q = image.bytes.count             // a multiple of 8
    image.bytes += block
    image.put(UInt32(q - word), at: word)
    return image.bytes
}

@Suite("Strings: reading")
struct StringReadTests {
    @Test("Official fixture: present, empty, inner NUL, multi-byte, absent")
    func fixture() throws {
        typealias S = CollSlot
        let result = withRoot(Fixtures.collections, identifier: collectionsID) { t throws in
            guard let name = try t.string(slot: S.name) else { throw FlatBufferError.missingRequiredField }
            #expect(array(name) == utf8("FlatBuffers") && name.count == 11)
            guard let empty = try t.string(slot: S.empty) else { throw FlatBufferError.missingRequiredField }
            #expect(empty.isEmpty && empty.count == 0)
            guard let nul = try t.string(slot: S.nul) else { throw FlatBufferError.missingRequiredField }
            #expect(array(nul) == [0x61, 0x00, 0x62])
            #expect(try nul.byte(at: 1) == 0)
            #expect(throws: FlatBufferError.indexOutOfRange) { try nul.byte(at: 3) }
            #expect(throws: FlatBufferError.indexOutOfRange) { try nul.byte(at: -1) }
            guard let multi = try t.string(slot: S.multi) else { throw FlatBufferError.missingRequiredField }
            // Length in bytes, not characters: 13 characters, 25 bytes.
            // #expect cannot decompose calls on ~Escapable values: evaluate first.
            let validated = array(try multi.validatedUTF8())
            let same = multi.elementsEqual(utf8("Привет, 世界 😀").span)
            let prefix = multi.elementsEqual(utf8("Привет").span)
            #expect(multi.count == 25 && validated == utf8("Привет, 世界 😀"))
            #expect(same && !prefix)
            if try t.string(slot: S.missing) != nil { Issue.record("missing string present") }
            #expect(throws: FlatBufferError.missingRequiredField) { _ = try t.requiredString(slot: S.missing) }
            #expect(array(try t.requiredString(slot: S.name)) == utf8("FlatBuffers"))
            // The view is a slice of the message itself, not a copy.
            #expect(name.utf8.withUnsafeBufferPointer { p in
                t.bytes.withUnsafeBufferPointer { m in
                    p.baseAddress! >= m.baseAddress! && p.baseAddress! < m.baseAddress! + m.count
                }
            })
            return 0
        }
        #expect(throws: Never.self) { try result.get() }
    }

    @Test("Hand-made strings: exact fit, terminator, length and alignment errors")
    func corruption() throws {
        func read(_ block: [UInt8]) -> Result<[UInt8], FlatBufferError> {
            withRoot(stringMessage(block)) { t throws in array(try t.requiredString(slot: 0)) }
        }
        #expect(try read([2, 0, 0, 0, 0x68, 0x69, 0]).get() == [0x68, 0x69])
        #expect(try read([0, 0, 0, 0, 0]).get() == [])
        // Terminator replaced: the last byte is not zero.
        #expect(failure(read([2, 0, 0, 0, 0x68, 0x69, 0x21])) == .missingTerminator)
        // n bytes fit, the terminator does not.
        #expect(failure(read([2, 0, 0, 0, 0x68, 0x69])) == .outOfBounds)
        // Length larger than the frame, up to UInt32.max.
        for n: UInt32 in [3, 0x7FFF_FFFF, 0x8000_0000, .max] {
            #expect(failure(read(le(UInt64(n), width: 4) + [0x68, 0x69, 0])) == .outOfBounds)
        }
        // Length word cut short.
        #expect(failure(read([2, 0])) == .outOfBounds)
        // Invalid UTF-8 is not an error for the accessor, only for validation.
        let bad = withRoot(stringMessage([1, 0, 0, 0, 0xFF, 0])) { t throws in
            let s = try t.requiredString(slot: 0)
            #expect(throws: FlatBufferError.invalidUTF8) { _ = try s.validatedUTF8() }
            return s.count
        }
        #expect(try bad.get() == 1)
    }

    @Test("Misaligned string word is invalidAlignment")
    func misaligned() throws {
        var bytes = stringMessage([0, 2, 0, 0, 0, 0x68, 0x69, 0])
        let refAt = Int(Image(bytes).u32(at: 0)) + 4
        var image = Image(bytes)
        image.put(image.u32(at: refAt) + 1, at: refAt)
        bytes = image.bytes
        #expect(failure(withRoot(bytes) { t throws in try t.string(slot: 0)?.count }) == .invalidAlignment)
    }

    @Test("String vector elements, out-of-range index, bad element offsets")
    func stringVector() throws {
        let names = withRoot(Fixtures.collections, identifier: collectionsID) { t throws in
            guard let v = try t.stringVector(slot: CollSlot.names) else { throw FlatBufferError.missingRequiredField }
            #expect(throws: FlatBufferError.indexOutOfRange) { _ = try v.string(at: v.count) }
            #expect(throws: FlatBufferError.indexOutOfRange) { _ = try v.string(at: -1) }
            return try (0 ..< v.count).map { array(try v.string(at: $0)) }
        }
        #expect(try names.get() == [utf8("alpha"), [], utf8("γ")])
    }
}

@Suite("Strings: UTF-8 validation")
struct UTF8Tests {
    static let valid: [[UInt8]] = [
        [], [0x00], [0x7F], [0xC2, 0x80], [0xDF, 0xBF], [0xE0, 0xA0, 0x80], [0xED, 0x9F, 0xBF],
        [0xEE, 0x80, 0x80], [0xEF, 0xBF, 0xBF], [0xF0, 0x90, 0x80, 0x80], [0xF4, 0x8F, 0xBF, 0xBF],
        [0x61, 0x00, 0x62], utf8("Привет, 世界 😀"),
    ]
    static let invalid: [[UInt8]] = [
        [0x80], [0xBF], [0xC0, 0x80], [0xC1, 0xBF], [0xC2], [0xC2, 0x41], [0xE0, 0x80, 0x80],
        [0xE0, 0x9F, 0xBF], [0xED, 0xA0, 0x80], [0xED, 0xBF, 0xBF], [0xE2, 0x82], [0xF0, 0x80, 0x80, 0x80],
        [0xF0, 0x8F, 0xBF, 0xBF], [0xF4, 0x90, 0x80, 0x80], [0xF5, 0x80, 0x80, 0x80], [0xFF],
        [0xF0, 0x9F, 0x98], [0x61, 0xE2, 0x82, 0x41], [0xE2, 0x82, 0xAC, 0x80],
    ]

    @Test("Boundary cases of Table 3-7")
    func boundaries() {
        for bytes in Self.valid {
            let ok = isValidUTF8(bytes.span)
            #expect(ok, "\(bytes)")
        }
        for bytes in Self.invalid {
            let ok = isValidUTF8(bytes.span)
            #expect(!ok, "\(bytes)")
        }
    }

    @Test("Agrees with the standard library on every 1- and 2-byte input and random longer ones")
    func agreesWithStandardLibrary() {
        func reference(_ bytes: [UInt8]) -> Bool { String(validating: bytes, as: UTF8.self) != nil }
        for a in 0 ... 255 {
            let single = [UInt8(a)]
            let ok = isValidUTF8(single.span)
            #expect(ok == reference(single))
            for b in 0 ... 255 {
                let bytes = [UInt8(a), UInt8(b)]
                if isValidUTF8(bytes.span) != reference(bytes) { Issue.record("\(bytes)") }
            }
        }
        // Random sequences biased towards lead and continuation bytes.
        var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
        let pool: [UInt8] = [0x00, 0x41, 0x7F, 0x80, 0x8F, 0x90, 0x9F, 0xA0, 0xBF, 0xC0, 0xC2, 0xDF,
                             0xE0, 0xE1, 0xEC, 0xED, 0xEE, 0xEF, 0xF0, 0xF1, 0xF3, 0xF4, 0xF5, 0xFF]
        for _ in 0 ..< 200_000 {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let length = Int(seed >> 61) + 1
            var bytes: [UInt8] = []
            for i in 0 ..< length {
                let r = Int((seed >> UInt64(8 * (i % 7))) & 0xFF)
                bytes.append(r % 3 == 0 ? UInt8(r) : pool[r % pool.count])
            }
            if isValidUTF8(bytes.span) != reference(bytes) { Issue.record("\(bytes)") }
        }
    }
}

@Suite("Strings: writing")
struct StringWriteTests {
    @Test("Layout: [n][bytes][00] with padding to 4; empty string keeps its NUL")
    func layout() throws {
        let run = build(Slots<1>(), capacity: 64) { b throws(FlatBufferError) in
            let empty = try b.createString([UInt8]().span)
            #expect(empty.position == 8)  // [00 00 00 00][00 pad pad pad]
            let hi = try b.createString(utf8("hi").span)
            #expect(hi.position == 16)
            try b.startTable(fieldCount: 1)
            try b.addOffset(slot: 0, target: hi)
            let root = try b.endTable(as: SampleKind.self)
            try b.finish(root: root)
        }
        let bytes = try #require(run.bytes)
        #expect(bytes.suffix(16) == [2, 0, 0, 0, 0x68, 0x69, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
        #expect(try withRoot(bytes) { t throws in array(try t.requiredString(slot: 0)) }.get() == utf8("hi"))
    }

    @Test("Inner NUL and multi-byte text round trip")
    func roundTrip() throws {
        for text in [[0x61, 0x00, 0x62], utf8("Привет, 世界 😀"), [0x00], []] as [[UInt8]] {
            let run = build(Slots<1>(), capacity: 128) { b throws(FlatBufferError) in
                let s = try b.createString(text.span)
                try b.startTable(fieldCount: 1)
                try b.addOffset(slot: 0, target: s)
                try b.finish(root: try b.endTable(as: SampleKind.self))
            }
            let bytes = try #require(run.bytes)
            #expect(try withRoot(bytes) { t throws in array(try t.requiredString(slot: 0)) }.get() == text)
        }
    }

    @Test("Invalid UTF-8 is refused before any write and blocks publication",
          arguments: UTF8Tests.invalid.indices)
    func invalidInput(index: Int) {
        let input = UTF8Tests.invalid[index]
        let run = build(Slots<1>(), capacity: 64) { b throws(FlatBufferError) in
            _ = try b.createString(input.span)
        }
        #expect(run.error == .invalidUTF8)
        #expect(run.state == .failed && run.used == 0)
    }

    @Test("createString inside a table, and one byte short")
    func stateAndSpace() {
        let nested = build(Slots<1>(), capacity: 64) { b throws(FlatBufferError) in
            try b.startTable(fieldCount: 1)
            _ = try b.createString(utf8("x").span)
        }
        #expect(nested.error == .invalidState && nested.state == .failed)
        // "abc" needs 4 + 3 + 1 = 8 bytes.
        let exact = build(Slots<1>(), capacity: 8) { b throws(FlatBufferError) in
            _ = try b.createString(utf8("abc").span)
        }
        #expect(exact.error == nil && exact.used == 8)
        let short = build(Slots<1>(), capacity: 7) { b throws(FlatBufferError) in
            _ = try b.createString(utf8("abc").span)
        }
        #expect(short.error == .bufferTooSmall && short.used == 0)
    }
}
