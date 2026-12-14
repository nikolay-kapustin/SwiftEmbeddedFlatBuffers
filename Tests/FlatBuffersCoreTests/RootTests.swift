import Testing
@testable import FlatBuffersCore

// Frame, identifier, root offset and the table/vtable header (§3.3, steps 1–4).

@Suite("Root: frame and identifier")
struct RootFrameTests {
    @Test("flatc output of Sample.fbs equals the hand-made §4.5 bytes")
    func officialMatchesManual() {
        #expect(Fixtures.sample == sampleMessage)
    }

    @Test("Reads 42 from the manual and the official sample, with and without ID check")
    func readsSample() {
        for bytes in [sampleMessage, Fixtures.sample] {
            for id in [testID, nil] {
                let value = withRoot(bytes, identifier: id) { t throws in
                    try t.uint16(slot: 0)
                }
                #expect(value == .success(42))
            }
        }
    }

    @Test("Size-prefixed official sample: prefix is checked, alignment stays relative to B")
    func sizePrefixed() throws {
        let bytes = Fixtures.samplePrefixed
        #expect(Image(bytes).u32(at: 0) == UInt32(bytes.count - 4))
        let value = withRoot(bytes, framing: .sizePrefixed, identifier: testID) {
            t throws in (t.position, try t.uint16(slot: 0))
        }
        #expect(try value.get() == (20, 42))
        // Without the prefix flag, the size word is taken as the root offset.
        #expect(failure(withRoot(bytes) { _ in 0 }) == .outOfBounds)
        // The plain sample is not a size-prefixed frame.
        #expect(failure(withRoot(sampleMessage, framing: .sizePrefixed) { _ in 0 })
            == .invalidSizePrefix)
    }

    @Test("Prefix value must equal L − 4", arguments: [UInt32(0), 23, 25, 28, 0x8000_0000, .max])
    func wrongPrefix(size: UInt32) {
        var image = Image(Fixtures.samplePrefixed)
        image.put(size, at: 0)
        #expect(failure(withRoot(image.bytes, framing: .sizePrefixed) { _ in 0 })
            == .invalidSizePrefix)
    }

    @Test("Every byte of the identifier is compared", arguments: 0 ..< 4)
    func wrongIdentifier(byte: Int) {
        var image = Image(sampleMessage)
        image.bytes[4 + byte] ^= 0x20
        #expect(failure(withRoot(image.bytes, identifier: testID) { _ in 0 })
            == .invalidFileIdentifier)
        // Without an expected identifier the bytes are not read at all.
        #expect(withRoot(image.bytes) { t throws in try t.uint16(slot: 0) }
            == .success(42))
        // A size-prefixed frame keeps the identifier at R + 4 = 8.
        var prefixed = Image(Fixtures.samplePrefixed)
        prefixed.bytes[8 + byte] ^= 0x20
        #expect(failure(withRoot(prefixed.bytes, framing: .sizePrefixed, identifier: testID) { _ in 0 })
            == .invalidFileIdentifier)
    }

    @Test("Truncating the §4.5 sample at every byte fails with outOfBounds")
    func truncatedPlain() {
        for length in 0 ..< sampleMessage.count {
            let bytes = Array(sampleMessage[..<length])
            for id in [testID, nil] {
                #expect(failure(withRoot(bytes, identifier: id) { _ in 0 }) == .outOfBounds,
                        "length \(length), id \(id != nil)")
            }
        }
    }

    @Test("Truncating the prefixed sample: header first, then the size check")
    func truncatedPrefixed() {
        let full = Fixtures.samplePrefixed
        for length in 0 ..< full.count {
            let bytes = Array(full[..<length])
            let expected: FlatBufferError = length < 12 ? .outOfBounds : .invalidSizePrefix
            #expect(failure(withRoot(bytes, framing: .sizePrefixed, identifier: testID) { _ in 0 })
                == expected, "length \(length)")
            // A prefix rewritten to match the cut does not hide the truncation.
            if length >= 12 {
                var image = Image(bytes)
                image.put(UInt32(length - 4), at: 0)
                #expect(failure(withRoot(image.bytes, framing: .sizePrefixed, identifier: testID) { _ in 0 })
                    == .outOfBounds, "length \(length)")
            }
        }
    }

    @Test("A message of at least 2³¹ bytes is never accepted")
    func lengthLimit() {
        #expect(FlatBufferLimits.maxMessageLength == 0x7FFF_FFFF)
    }
}

@Suite("Root: offset")
struct RootOffsetTests {
    /// The sample with its root offset replaced.
    func withRootOffset(_ d: UInt32, identifier: FileIdentifier? = testID) -> FlatBufferError? {
        var image = Image(sampleMessage)
        image.put(d, at: 0)
        return failure(withRoot(image.bytes, identifier: identifier) { _ in 0 })
    }

    @Test("Root offsets into the header are invalidOffset")
    func intoHeader() {
        for d: UInt32 in 0 ..< 8 { #expect(withRootOffset(d) == .invalidOffset, "d=\(d)") }
        for d: UInt32 in 0 ..< 4 { #expect(withRootOffset(d, identifier: nil) == .invalidOffset) }
    }

    @Test("Root offsets beyond the frame are outOfBounds, without narrowing",
          arguments: [UInt32(24), 25, 28, 0x7FFF_FFFF, 0x8000_0000, 0xFFFF_FFFC, .max])
    func beyondFrame(d: UInt32) {
        #expect(withRootOffset(d) == .outOfBounds)
    }

    @Test("A root that is not 4-byte aligned is invalidAlignment", arguments: [UInt32(9), 10, 11, 17, 18, 19])
    func misaligned(d: UInt32) {
        #expect(withRootOffset(d) == .invalidAlignment)
    }

    @Test("Root at the last word: soffset readable, vtable checked next")
    func lastWord() {
        // T = 20: s = 0x002A0000 → V far before the start.
        #expect(withRootOffset(20) == .outOfBounds)
    }
}

@Suite("Root: table header and vtable")
struct RootVTableTests {
    /// Sample bytes: T = 16, V = 10, header end 8.
    func withSoffset(_ s: Int32, identifier: FileIdentifier? = testID) -> FlatBufferError? {
        var image = Image(sampleMessage)
        image.put(s, at: 16)
        return failure(withRoot(image.bytes, identifier: identifier) { _ in 0 })
    }

    @Test("soffset 0 is invalidVTable")
    func zeroSoffset() { #expect(withSoffset(0) == .invalidVTable) }

    @Test("soffset extremes never overflow", arguments: [Int32.min, Int32.min + 1, Int32.max, 17, -9, -100])
    func extremeSoffset(s: Int32) {
        #expect(withSoffset(s) == .outOfBounds)
    }

    @Test("vtable inside the header is invalidOffset")
    func vtableInHeader() {
        #expect(withSoffset(16) == .invalidOffset)   // V = 0
        #expect(withSoffset(12) == .invalidOffset)   // V = 4, inside "TEST"
        #expect(withSoffset(10) == .invalidOffset)   // V = 6
        // Without an identifier the header ends at 4: V = 4 is permitted,
        // and then its contents are judged ("TE" = vBytes 0x4554, too long).
        #expect(withSoffset(12, identifier: nil) == .outOfBounds)
    }

    @Test("Odd vtable position is invalidAlignment")
    func oddVTable() { #expect(withSoffset(7) == .invalidAlignment) } // V = 9

    @Test("vtable header must fit: V + 4 ≤ L")
    func vtableHeaderBeyondEnd() {
        // V = 22: [22, 26) crosses the end of a 24-byte message.
        #expect(withSoffset(-6) == .outOfBounds)
        // V = 20 fits the header (0x0000, 0x002A): vBytes 0 → invalidVTable.
        #expect(withSoffset(-4) == .invalidVTable)
    }

    /// Sample bytes with vtable fields replaced (V = 10).
    func withVTable(vBytes: UInt16 = 6, objectBytes: UInt16 = 8) -> FlatBufferError? {
        var image = Image(sampleMessage)
        image.put(vBytes, at: 10)
        image.put(objectBytes, at: 12)
        return failure(withRoot(image.bytes, identifier: testID) { _ in 0 })
    }

    @Test("vtable length must be even and at least 4", arguments: [UInt16(0), 1, 2, 3, 5, 7])
    func badVTableLength(vBytes: UInt16) {
        #expect(withVTable(vBytes: vBytes) == .invalidVTable)
    }

    @Test("Object length must be at least 4", arguments: [UInt16(0), 1, 2, 3])
    func badObjectLength(objectBytes: UInt16) {
        #expect(withVTable(objectBytes: objectBytes) == .invalidVTable)
    }

    @Test("Object length need not be a multiple of 4")
    func oddObjectLength() {
        // Field 0 at f = 6, width 2: objectBytes 8 is the minimum it needs.
        #expect(withVTable(objectBytes: 7) == nil)
        let read = { (image: Image) in
            withRoot(image.bytes, identifier: testID) { t throws in try t.uint16(slot: 0) }
        }
        var image = Image(sampleMessage)
        image.put(UInt16(7), at: 12)
        #expect(read(image) == .failure(.invalidVTable))  // field crosses the object end
        image.put(UInt16(5), at: 12)
        #expect(read(image) == .failure(.invalidVTable))
    }

    @Test("vtable or object past the end is outOfBounds")
    func rangesBeyondEnd() {
        #expect(withVTable(objectBytes: 9) == .outOfBounds)     // [16, 25)
        #expect(withVTable(objectBytes: .max) == .outOfBounds)
        #expect(withVTable(vBytes: .max - 1) == .outOfBounds)   // even, too long
    }

    @Test("vtable overlapping the object is invalidVTable")
    func overlap() {
        // [10, 18) runs into the table at 16.
        #expect(withVTable(vBytes: 8) == .invalidVTable)
        #expect(withVTable(vBytes: 14) == .invalidVTable)
    }

    @Test("vtable to the right of its table (negative soffset) is accepted")
    func vtableOnTheRight() throws {
        // [root 8][pad][T=8: s=-8, u16 at f=4 = 42, pad][V=16: 6, 8, 4]
        var image = Image(count: 22)
        image.put(UInt32(8), at: 0)
        image.put(Int32(-8), at: 8)
        image.put(UInt16(42), at: 12)
        image.put(UInt16(6), at: 16)
        image.put(UInt16(8), at: 18)
        image.put(UInt16(4), at: 20)
        let value = withRoot(image.bytes) { t throws in
            (t.vtablePosition, try t.uint16(slot: 0))
        }
        #expect(try value.get() == (16, 42))
        // Object [8, 17) would now run into the vtable at 16.
        image.put(UInt16(9), at: 18)
        #expect(failure(withRoot(image.bytes) { _ in 0 }) == .invalidVTable)
    }

    @Test("Error precedence follows the documented order")
    func precedence() {
        // Wrong ID and an invalid root offset: the ID is checked first.
        var image = Image(sampleMessage)
        image.bytes[4] = 0
        image.put(UInt32(0), at: 0)
        #expect(failure(withRoot(image.bytes, identifier: testID) { _ in 0 }) == .invalidFileIdentifier)
        // Misaligned and out-of-frame root: range first.
        #expect(RootOffsetTests().withRootOffset(25) == .outOfBounds)
    }
}
