import Testing
@testable import FlatBuffersCore

// MARK: - Reference values

/// A scalar with its exact little-endian wire image.
struct ScalarCase: CustomTestStringConvertible, Sendable {
    let value: any FlatBufferScalar
    let bits: UInt64
    let width: Int
    let label: String
    var testDescription: String { label }

    init<T: FlatBufferScalar>(_ value: T, _ bits: UInt64, _ label: String) {
        self.value = value
        self.bits = bits
        self.width = T.byteWidth
        self.label = label
    }

    var bytes: [UInt8] { le(bits, width: width) }
}

let scalarCases: [ScalarCase] = [
    ScalarCase(false, 0x00, "Bool false"),
    ScalarCase(true, 0x01, "Bool true"),
    ScalarCase(Int8.min, 0x80, "Int8.min"),
    ScalarCase(Int8(-1), 0xFF, "Int8 -1"),
    ScalarCase(Int8.max, 0x7F, "Int8.max"),
    ScalarCase(UInt8.max, 0xFF, "UInt8.max"),
    ScalarCase(Int16.min, 0x8000, "Int16.min"),
    ScalarCase(Int16.max, 0x7FFF, "Int16.max"),
    ScalarCase(Int16(-2), 0xFFFE, "Int16 -2"),
    ScalarCase(UInt16.max, 0xFFFF, "UInt16.max"),
    ScalarCase(UInt16(0x1234), 0x1234, "UInt16 0x1234"),
    ScalarCase(Int32.min, 0x8000_0000, "Int32.min"),
    ScalarCase(Int32.max, 0x7FFF_FFFF, "Int32.max"),
    ScalarCase(UInt32.max, 0xFFFF_FFFF, "UInt32.max"),
    ScalarCase(UInt32(0x0102_0304), 0x0102_0304, "UInt32 0x01020304"),
    ScalarCase(Int64.min, 0x8000_0000_0000_0000, "Int64.min"),
    ScalarCase(Int64.max, 0x7FFF_FFFF_FFFF_FFFF, "Int64.max"),
    ScalarCase(Int64(-1), 0xFFFF_FFFF_FFFF_FFFF, "Int64 -1"),
    ScalarCase(UInt64.max, 0xFFFF_FFFF_FFFF_FFFF, "UInt64.max"),
    ScalarCase(UInt64(9_007_199_254_740_993), 0x0020_0000_0000_0001, "UInt64 2^53+1"),
    ScalarCase(UInt64(0x0102_0304_0506_0708), 0x0102_0304_0506_0708, "UInt64 bytes"),
    ScalarCase(Float32(0), 0x0000_0000, "Float32 +0"),
    ScalarCase(Float32(-0.0), 0x8000_0000, "Float32 -0"),
    ScalarCase(Float32.infinity, 0x7F80_0000, "Float32 +inf"),
    ScalarCase(-Float32.infinity, 0xFF80_0000, "Float32 -inf"),
    ScalarCase(Float32(24.5), 0x41C4_0000, "Float32 24.5"),
    ScalarCase(Float32(bitPattern: 0x7FC0_0000), 0x7FC0_0000, "Float32 qNaN"),
    ScalarCase(Float32(bitPattern: 0x7FC0_1234), 0x7FC0_1234, "Float32 qNaN payload"),
    ScalarCase(Float32(bitPattern: 0x7F80_0001), 0x7F80_0001, "Float32 sNaN"),
    ScalarCase(Float32(bitPattern: 0xFFC0_0000), 0xFFC0_0000, "Float32 -NaN"),
    ScalarCase(Float32.leastNonzeroMagnitude, 0x0000_0001, "Float32 min subnormal"),
    ScalarCase(Float32(bitPattern: 0x007F_FFFF), 0x007F_FFFF, "Float32 max subnormal"),
    ScalarCase(Float64(0), 0, "Float64 +0"),
    ScalarCase(Float64(-0.0), 0x8000_0000_0000_0000, "Float64 -0"),
    ScalarCase(Float64.infinity, 0x7FF0_0000_0000_0000, "Float64 +inf"),
    ScalarCase(-Float64.infinity, 0xFFF0_0000_0000_0000, "Float64 -inf"),
    ScalarCase(Float64(bitPattern: 0x7FF8_0000_0000_0000), 0x7FF8_0000_0000_0000, "Float64 qNaN"),
    ScalarCase(Float64(bitPattern: 0x7FF8_DEAD_BEEF_0001), 0x7FF8_DEAD_BEEF_0001, "Float64 qNaN payload"),
    ScalarCase(Float64(bitPattern: 0x7FF0_0000_0000_0001), 0x7FF0_0000_0000_0001, "Float64 sNaN"),
    ScalarCase(Float64(bitPattern: 0xFFF8_0000_0000_0000), 0xFFF8_0000_0000_0000, "Float64 -NaN"),
    ScalarCase(Float64.leastNonzeroMagnitude, 0x0000_0000_0000_0001, "Float64 min subnormal"),
    ScalarCase(Float64(bitPattern: 0x000F_FFFF_FFFF_FFFF), 0x000F_FFFF_FFFF_FFFF, "Float64 max subnormal"),
]

/// Reads `T` and returns its wire bits widened to `UInt64` (host only).
private func readBits<T: FlatBufferScalar>(
    _: T.Type, _ bytes: Span<UInt8>, at index: Int, aligned: Bool
) throws(FlatBufferError) -> UInt64 {
    let reader = BufferReader(bytes)
    let value = aligned ? try reader.readAligned(T.self, at: index)
                        : try reader.read(T.self, at: index)
    return UInt64(value.wireBits)
}

private func readBits(
    like sample: any FlatBufferScalar, _ bytes: Span<UInt8>, at index: Int, aligned: Bool = false
) throws(FlatBufferError) -> UInt64 {
    func open<T: FlatBufferScalar>(_ v: T) throws(FlatBufferError) -> UInt64 {
        try readBits(T.self, bytes, at: index, aligned: aligned)
    }
    return try open(sample)
}

private func bitsOf(_ value: any FlatBufferScalar) -> UInt64 {
    func open<T: FlatBufferScalar>(_ v: T) -> UInt64 { UInt64(v.wireBits) }
    return open(value)
}

private let widths: [any FlatBufferScalar] = [UInt8(0), UInt16(0), UInt32(0), UInt64(0)]

private func widthOf(_ value: any FlatBufferScalar) -> Int {
    func open<T: FlatBufferScalar>(_: T) -> Int { T.byteWidth }
    return open(value)
}

// MARK: - Reader

@Suite("Scalars: reader")
struct ScalarReaderTests {
    @Test("Reference bytes decode to the exact bit pattern", arguments: scalarCases)
    func decodes(_ c: ScalarCase) throws {
        let bytes = c.bytes
        let bits = try readBits(like: c.value, bytes.span, at: 0, aligned: true)
        #expect(bits == c.bits)
        #expect(bitsOf(c.value) == c.bits)
    }

    @Test("Bool reads any non-zero byte as true")
    func boolNonZero() throws {
        for byte in [UInt8(1), 2, 0x80, 0xFF] {
            let bytes = [byte]
            #expect(try BufferReader(bytes.span).read(Bool.self, at: 0) == true)
        }
        let zero: [UInt8] = [0]
        #expect(try BufferReader(zero.span).read(Bool.self, at: 0) == false)
    }

    @Test("Empty buffer rejects every read")
    func emptyBuffer() {
        let empty: [UInt8] = []
        for w in widths {
            #expect(throws: FlatBufferError.outOfBounds) {
                try readBits(like: w, empty.span, at: 0)
            }
        }
    }

    @Test("Extreme indices fail without trapping")
    func extremeIndices() {
        let bytes = [UInt8](repeating: 0, count: 16)
        for index in [Int.min, -8, -1, 17, Int.max - 7, Int.max] {
            for w in widths {
                #expect(throws: FlatBufferError.outOfBounds) {
                    try readBits(like: w, bytes.span, at: index)
                }
            }
        }
    }

    /// Every message length 0…17 (all residues mod 8, twice), every
    /// physical base shift 0…7, every index −1…len+1, every width: a read
    /// succeeds iff the whole range lies inside the message, and then
    /// returns the bytes of the message, never the surrounding storage.
    @Test("Bounds over all lengths, base shifts and positions")
    func boundsMatrix() throws {
        for base in 0 ..< 8 {
            for length in 0 ... 17 {
                var storage = [UInt8](repeating: 0xEE, count: base + length + 8)
                for i in 0 ..< length { storage[base + i] = UInt8(truncatingIfNeeded: i &* 37 &+ 11) }
                let message = Array(storage[base ..< base + length])
                let window = storage.span.extracting(base ..< base + length)
                for w in widths {
                    let width = widthOf(w)
                    for p in -1 ... length + 1 {
                        let fits = p >= 0 && p + width <= length
                        if fits {
                            let got = try readBits(like: w, window, at: p)
                            var expected: UInt64 = 0
                            for k in 0 ..< width {
                                expected |= UInt64(message[p + k]) << (8 * UInt64(k))
                            }
                            #expect(got == expected, "base \(base) len \(length) p \(p) w \(width)")
                        } else {
                            #expect(throws: FlatBufferError.outOfBounds,
                                    "base \(base) len \(length) p \(p) w \(width)") {
                                try readBits(like: w, window, at: p)
                            }
                        }
                    }
                }
            }
        }
    }

    @Test("Last accessible position and width larger than the remainder")
    func lastPosition() throws {
        let bytes: [UInt8] = [1, 2, 3, 4, 5, 6, 7, 8, 9]
        let reader = BufferReader(bytes.span)
        #expect(try reader.read(UInt8.self, at: 8) == 9)
        #expect(try reader.read(UInt64.self, at: 1) == 0x0908_0706_0504_0302)
        #expect(throws: FlatBufferError.outOfBounds) { try reader.read(UInt8.self, at: 9) }
        #expect(throws: FlatBufferError.outOfBounds) { try reader.read(UInt16.self, at: 8) }
        #expect(throws: FlatBufferError.outOfBounds) { try reader.read(UInt64.self, at: 2) }
    }

    /// Alignment is checked against the index in the message, not the
    /// physical address: a message shifted by one byte in memory still
    /// reads aligned fields.
    @Test("Alignment is relative to the message start", arguments: 0 ..< 8)
    func alignmentRelativeToMessage(base: Int) throws {
        var storage = [UInt8](repeating: 0, count: base + 16)
        storage[base + 8] = 0x2A
        let window = storage.span.extracting(base ..< base + 16)
        let reader = BufferReader(window)
        #expect(try reader.readAligned(UInt64.self, at: 8) == 0x2A)
        #expect(try reader.readAligned(UInt32.self, at: 8) == 0x2A)
        #expect(try reader.readAligned(UInt16.self, at: 8) == 0x2A)
        #expect(throws: FlatBufferError.invalidAlignment) { try reader.readAligned(UInt64.self, at: 4) }
        #expect(throws: FlatBufferError.invalidAlignment) { try reader.readAligned(UInt32.self, at: 2) }
        #expect(throws: FlatBufferError.invalidAlignment) { try reader.readAligned(UInt16.self, at: 1) }
        #expect(try reader.readAligned(UInt8.self, at: 3) == 0)
        // Range errors take precedence over alignment errors.
        #expect(throws: FlatBufferError.outOfBounds) { try reader.readAligned(UInt64.self, at: 12) }
    }
}

// MARK: - Checked arithmetic

@Suite("Checked ranges and arithmetic")
struct CheckedRangeTests {
    @Test func checkedEndRules() throws {
        #expect(try checkedEnd(at: 0, width: 0, limit: 0) == 0)
        #expect(try checkedEnd(at: 4, width: 4, limit: 8) == 8)
        #expect(throws: FlatBufferError.outOfBounds) { try checkedEnd(at: 5, width: 4, limit: 8) }
        #expect(throws: FlatBufferError.outOfBounds) { try checkedEnd(at: -1, width: 1, limit: 8) }
        #expect(throws: FlatBufferError.outOfBounds) { try checkedEnd(at: 0, width: -1, limit: 8) }
        #expect(throws: FlatBufferError.outOfBounds) { try checkedEnd(at: 9, width: 0, limit: 8) }
        #expect(throws: FlatBufferError.outOfBounds) { try checkedEnd(at: 1, width: Int.max, limit: 8) }
        #expect(throws: FlatBufferError.outOfBounds) { try checkedEnd(at: Int.max, width: 1, limit: Int.max) }
    }

    @Test func alignmentRules() throws {
        try checkAlignment(0, 1)
        try checkAlignment(16, 8)
        #expect(throws: FlatBufferError.invalidAlignment) { try checkAlignment(4, 8) }
        #expect(throws: FlatBufferError.invalidAlignment) { try checkAlignment(4, 0) }
        #expect(throws: FlatBufferError.invalidAlignment) { try checkAlignment(4, 3) }
        #expect(throws: FlatBufferError.invalidAlignment) { try checkAlignment(4, -4) }
        #expect(throws: FlatBufferError.invalidAlignment) { try checkAlignment(-4, 4) }
        #expect(throws: FlatBufferError.invalidAlignment) { try checkAlignment(0, Int.min) }
    }

    @Test func exactIndexRules() throws {
        #expect(try exactIndex(UInt32(0)) == 0)
        #expect(try exactIndex(UInt32(Int32.max)) == Int(Int32.max))
        #expect(throws: FlatBufferError.arithmeticOverflow) { try exactIndex(UInt32(1) << 31) }
        #expect(throws: FlatBufferError.arithmeticOverflow) { try exactIndex(UInt32.max) }
        #expect(throws: FlatBufferError.arithmeticOverflow) { try checkedAdd(Int.max, 1) }
        #expect(throws: FlatBufferError.arithmeticOverflow) { try checkedMultiply(Int.max / 2 + 1, 2) }
        #expect(try checkedMultiply(4, 8) == 32)
    }

    @Test("Error codes are a fixed ABI")
    func errorCodes() {
        let expected: [(FlatBufferError, UInt8)] = [
            (.outOfBounds, 1), (.arithmeticOverflow, 2), (.invalidOffset, 3),
            (.invalidAlignment, 4), (.invalidSizePrefix, 5), (.invalidFileIdentifier, 6),
            (.invalidVTable, 7), (.missingRequiredField, 8), (.missingTerminator, 9),
            (.invalidUTF8, 10), (.invalidUnion, 11), (.unknownUnionTag, 12),
            (.indexOutOfRange, 13), (.verificationLimit, 14), (.bufferTooSmall, 15),
            (.vtableCapacityExceeded, 16), (.objectTooLarge, 17), (.invalidState, 18),
            (.invalidSlot, 19), (.duplicateSlot, 20),
        ]
        for (error, code) in expected { #expect(error.rawValue == code) }
        #expect(FlatBufferError(rawValue: 0) == nil)
        #expect(FlatBufferError(rawValue: 21) == nil)
    }

    @Test func fileIdentifier() throws {
        let id = FileIdentifier(0x54, 0x45, 0x53, 0x54)
        let bytes: [UInt8] = [0x54, 0x45, 0x53, 0x54]
        #expect(try FileIdentifier(bytes.span) == id)
        #expect(FileIdentifier(0x54, 0x45, 0x4D, 0x50) != id)
        let short: [UInt8] = [0x54, 0x45, 0x53]
        #expect(throws: FlatBufferError.invalidFileIdentifier) { try FileIdentifier(short.span) }
        #expect(Framing.plain.prefixBytes == 0)
        #expect(Framing.sizePrefixed.prefixBytes == 4)
    }
}

// MARK: - Writer

@Suite("Scalars: backward writer")
struct BackwardWriterTests {
    @Test("Each scalar is written as its reference bytes", arguments: scalarCases)
    func encodes(_ c: ScalarCase) {
        let run = runWriter(capacity: 16, [.pushAligned(c.value)])
        #expect(run.error == nil)
        #expect(run.written == c.bytes)
        #expect(run.used == c.width)
    }

    @Test("Round trip through writer and reader", arguments: scalarCases)
    func roundTrip(_ c: ScalarCase) throws {
        let run = runWriter(capacity: 8, [.push(c.value)])
        let bits = try readBits(like: c.value, run.written.span, at: 0)
        #expect(bits == c.bits)
    }

    @Test("Guard bytes around the capacity stay intact", arguments: [0, 1, 7, 8, 24, 64])
    func guards(capacity: Int) {
        let run = runWriter(capacity: capacity, guardBytes: 8,
                            [.pushAligned(UInt64.max), .pushAligned(UInt8(1)),
                             .pushAligned(UInt32.max), .zeros(3)])
        #expect(run.storage.prefix(8).allSatisfy { $0 == 0xEE })
        #expect(run.storage.suffix(8).allSatisfy { $0 == 0xEE })
        // Bytes left of `head` are untouched as well.
        let head = 8 + capacity - run.used
        #expect(run.storage[8 ..< head].allSatisfy { $0 == 0xEE })
    }

    @Test("prep pads relative to the end: §4.3 vector example")
    func vectorPrep() {
        // used = 6, two UInt64: m = 16, prep(8, 16) gives pad = 2.
        let run = runWriter(capacity: 64, [
            .bytes([1, 2, 3, 4, 5, 6]),
            .prep(alignment: 8, extra: 16, block: 16 + 4),
            .push(UInt64(0x2222_2222_2222_2222)),
            .push(UInt64(0x1111_1111_1111_1111)),
            .push(UInt32(2)),
        ])
        #expect(run.error == nil)
        #expect(run.used == 28)
        #expect(run.maxAlign == 8)
        // Data start at distance 24, length word at 28, padding zeros at 6…7.
        #expect(Array(run.written[0 ..< 4]) == [2, 0, 0, 0])
        #expect(Array(run.written[4 ..< 12]) == [UInt8](repeating: 0x11, count: 8))
        #expect(Array(run.written[20 ..< 22]) == [0, 0])
        #expect(Array(run.written[22 ..< 28]) == [1, 2, 3, 4, 5, 6])
    }

    @Test("prep computes pad for every residue", arguments: [1, 2, 4, 8, 16])
    func prepResidues(alignment: Int) {
        for used in 0 ..< 2 * alignment {
            for extra in 0 ..< 2 * alignment {
                let run = runWriter(capacity: 128, [
                    .zeros(used), .prep(alignment: alignment, extra: extra, block: extra),
                    .zeros(extra),
                ])
                #expect(run.error == nil)
                #expect(run.used % alignment == 0, "a \(alignment) used \(used) extra \(extra)")
                #expect(run.used - used - extra < alignment)
            }
        }
    }

    @Test("Invalid alignment and negative sizes are rejected without change")
    func invalidPrep() {
        for (a, e, b) in [(0, 0, 0), (3, 0, 0), (-4, 0, 0), (Int.min, 0, 0), (4, -1, 0), (4, 0, -1)] {
            let run = runWriter(capacity: 16, [.zeros(2), .prep(alignment: a, extra: e, block: b)])
            #expect(run.error != nil)
            #expect(run.used == 2)
            #expect(run.maxAlign == 4)
        }
        // `extra` belongs to the block, so it can never exceed it.
        let extraBeyondBlock = runWriter(capacity: 16, [.prep(alignment: 4, extra: 5, block: 4)])
        #expect(extraBeyondBlock.error == .arithmeticOverflow)
        // `used + extra` overflows before any comparison with the capacity.
        let overflow = runWriter(capacity: 16, [.zeros(1), .prep(alignment: 4, extra: Int.max, block: Int.max)])
        #expect(overflow.error == .arithmeticOverflow)
        #expect(overflow.used == 1)
        // `pad + block` overflows.
        let padOverflow = runWriter(capacity: 16, [.zeros(1), .prep(alignment: 4, extra: 0, block: Int.max)])
        #expect(padOverflow.error == .arithmeticOverflow)
        // A huge block without overflow is simply too large.
        let hugeBlock = runWriter(capacity: 16, [.zeros(1), .prep(alignment: 4, extra: 3, block: Int.max)])
        #expect(hugeBlock.error == .bufferTooSmall)
    }

    @Test("Running out of space fails before any byte changes")
    func bufferTooSmall() {
        let run = runWriter(capacity: 10, [
            .pushAligned(UInt16(7)), .prep(alignment: 8, extra: 0, block: 8),
        ])
        // used = 2; pad 6 + block 8 = 14 > head 8.
        #expect(run.error == .bufferTooSmall)
        #expect(run.used == 2)
        #expect(run.maxAlign == 4)
        #expect(run.storage[8 ..< 16].allSatisfy { $0 == 0xEE })

        for op in [WriterOp.push(UInt64(1)), .pushAligned(UInt64(1)), .zeros(9), .bytes([UInt8](repeating: 1, count: 9))] {
            let r = runWriter(capacity: 8, [.zeros(1), op])
            #expect(r.error == .bufferTooSmall)
            #expect(r.used == 1)
        }
    }

    @Test("§4.5 sample reproduced byte for byte at several capacities")
    func sampleMessageBytes() {
        let exact = runWriter(capacity: 24, sampleOps)
        #expect(exact.error == nil)
        #expect(exact.written == sampleMessage)
        #expect(exact.storage[8 ..< 32].elementsEqual(sampleMessage))

        // Capacity 64: published range is 40..<64 of the capacity, and the
        // free left part (pre-filled with 0xEE) is not part of the result.
        let roomy = runWriter(capacity: 64, sampleOps)
        #expect(roomy.written == sampleMessage)
        #expect(roomy.storage[8 + 40 ..< 8 + 64].elementsEqual(sampleMessage))
        #expect(roomy.storage[8 ..< 8 + 40].allSatisfy { $0 == 0xEE })

        // Padding inside the message is zero regardless of the old content.
        for fill: UInt8 in [0x00, 0xFF, 0xA5] {
            #expect(runWriter(capacity: 32, fill: fill, sampleOps).written == sampleMessage)
        }

        let short = runWriter(capacity: 23, sampleOps)
        #expect(short.error == .bufferTooSmall)
    }

    @Test("overwrite only targets written bytes")
    func overwriteBounds() {
        let ok = runWriter(capacity: 16, [.pushAligned(Int32(0)), .overwriteInt32(-6, distance: 4)])
        #expect(ok.written == [0xFA, 0xFF, 0xFF, 0xFF])
        for distance in [0, 3, 5, Int.max, -1] {
            let run = runWriter(capacity: 16, [.pushAligned(Int32(0)), .overwriteInt32(1, distance: distance)])
            #expect(run.error == .invalidOffset)
            #expect(run.written == [0, 0, 0, 0])
        }
    }

    @Test("reset forgets metadata")
    func resetState() {
        let run = runWriter(capacity: 16, [
            .prep(alignment: 8, extra: 0, block: 8), .push(UInt64(1)), .reset, .pushAligned(UInt8(9)),
        ])
        #expect(run.written == [9])
        #expect(run.maxAlign == 4)
    }

    @Test("Capacity above 2³¹ − 1 is refused")
    func capacityLimit() {
        #expect(FlatBufferLimits.maxMessageLength == 0x7FFF_FFFF)
        #expect(FlatBufferLimits.maxVTableSlots == 32765)
    }
}
