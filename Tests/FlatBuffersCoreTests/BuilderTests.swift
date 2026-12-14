import Testing
@testable import FlatBuffersCore

// FlatBufferBuilder: framing, states, failures and reset (§4.1, §4.5).

@Suite("Builder: §4.5 sample and framing")
struct BuilderFramingTests {
    @Test("§4.5 sample byte for byte at exact, larger and too small capacity")
    func sampleBytes() {
        let exact = build(Slots<1>(), capacity: 24) { b throws(FlatBufferError) in try buildSample(&b) }
        #expect(exact.error == nil)
        #expect(exact.bytes == sampleMessage)
        #expect(exact.bytes == Fixtures.sample)

        // Capacity 64: the result is 40..<64; the free left part keeps its
        // old content and the guard bytes are intact.
        let roomy = build(Slots<1>(), capacity: 64) { b throws(FlatBufferError) in try buildSample(&b) }
        #expect(roomy.bytes == sampleMessage)
        #expect(roomy.storage[8 + 40 ..< 8 + 64].elementsEqual(sampleMessage))
        #expect(roomy.storage[0 ..< 8 + 40].allSatisfy { $0 == 0xEE })
        #expect(roomy.storage[8 + 64 ..< 8 + 64 + 8].allSatisfy { $0 == 0xEE })

        let short = build(Slots<1>(), capacity: 23) { b throws(FlatBufferError) in try buildSample(&b) }
        #expect(short.error == .bufferTooSmall)
        #expect(short.state == .failed)
        #expect(short.bytes == nil)
        #expect(short.storage[0 ..< 8].allSatisfy { $0 == 0xEE })
        #expect(short.storage[8 + 23 ..< 8 + 23 + 8].allSatisfy { $0 == 0xEE })
    }

    @Test("Size prefix: identical to flatc --size-prefixed and readable")
    func sizePrefixed() throws {
        let run = build(Slots<1>(), capacity: 64) { b throws(FlatBufferError) in
            try buildSample(&b, framing: .sizePrefixed)
        }
        #expect(run.bytes == Fixtures.samplePrefixed)
        let bytes = try #require(run.bytes)
        #expect(Image(bytes).u32(at: 0) == UInt32(bytes.count - 4))
        let value = withRoot(bytes, framing: .sizePrefixed, identifier: testID) { t throws in
            try t.uint16(slot: 0)
        }
        #expect(try value.get() == 42)
        // Read as plain, the prefix is taken for the root offset and fails.
        #expect(failure(withRoot(bytes, identifier: testID) { _ in 0 }) != nil)
    }

    @Test("Without identifier the header is the root word alone")
    func noIdentifier() throws {
        let run = build(Slots<1>(), capacity: 64) { b throws(FlatBufferError) in
            try buildSample(&b, identifier: nil)
        }
        let bytes = try #require(run.bytes)
        // [root][pad 00 00][vtable 06 00 08 00 06 00][s][pad][42]: 20 bytes.
        #expect(bytes == [
            0x0C, 0x00, 0x00, 0x00, 0x00, 0x00, 0x06, 0x00, 0x08, 0x00, 0x06, 0x00,
            0x06, 0x00, 0x00, 0x00, 0x00, 0x00, 0x2A, 0x00,
        ])
        #expect(try withRoot(bytes) { t throws in try t.uint16(slot: 0) }.get() == 42)
        // Prefixed without identifier: [size][root]...
        let prefixed = build(Slots<1>(), capacity: 64) { b throws(FlatBufferError) in
            try buildSample(&b, framing: .sizePrefixed, identifier: nil)
        }
        let framed = try #require(prefixed.bytes)
        #expect(framed.count % 4 == 0)
        #expect(try withRoot(framed, framing: .sizePrefixed) { t throws in try t.uint16(slot: 0) }.get() == 42)
    }

    @Test("The frame length is a multiple of the largest alignment")
    func frameAlignment() throws {
        for framing in [Framing.plain, .sizePrefixed] {
            for id in [Optional(testID), nil] {
                let run = build(Slots<1>(), capacity: 96) { b throws(FlatBufferError) in
                    try b.startTable(fieldCount: 1)
                    try b.add(slot: 0, value: UInt64(0x0102_0304_0506_0708))
                    let root = try b.endTable(as: SampleKind.self)
                    try b.finish(root: root, framing: framing, identifier: id)
                }
                let bytes = try #require(run.bytes)
                #expect(bytes.count % 8 == 0)
                let value = withRoot(bytes, framing: framing, identifier: id) { t throws in
                    try t.uint64(slot: 0)
                }
                #expect(try value.get() == 0x0102_0304_0506_0708)
            }
        }
    }
}

@Suite("Builder: RuntimeContract TemperatureSensor")
struct BuilderContractTests {
    static let tempID = FileIdentifier(0x54, 0x45, 0x4D, 0x50) // "TEMP"
    enum SensorKind {}

    static func sensor<let N: Int>(
        _ b: inout FlatBufferBuilder<N>, framing: Framing, timestamp: UInt64 = 123456
    ) throws(FlatBufferError) {
        try b.startTable(fieldCount: 3)
        try b.add(slot: 0, value: UInt32(1), default: 0)
        try b.add(slot: 1, value: Float32(24.5), default: 0)
        try b.add(slot: 2, value: timestamp, default: 0)
        let root = try b.endTable(as: SensorKind.self)
        try b.finish(root: root, framing: framing, identifier: tempID)
    }

    @Test("N = 2: vtableCapacityExceeded before any field is written")
    func capacityTwo() {
        let run = build(Slots<2>(), capacity: 128) { b throws(FlatBufferError) in
            try Self.sensor(&b, framing: .plain)
        }
        #expect(run.error == .vtableCapacityExceeded)
        #expect(run.used == 0)
        #expect(run.state == .failed)
        #expect(run.bytes == nil)
    }

    @Test("N = 3: both framings read back; float bits and 2⁵³ + 1 exact",
          arguments: [Framing.plain, .sizePrefixed])
    func capacityThree(framing: Framing) throws {
        for timestamp: UInt64 in [123456, 9_007_199_254_740_993] {
            let run = build(Slots<3>(), capacity: 128) { b throws(FlatBufferError) in
                try Self.sensor(&b, framing: framing, timestamp: timestamp)
            }
            let bytes = try #require(run.bytes)
            let offset = framing.prefixBytes
            #expect(Array(bytes[offset + 4 ..< offset + 8]) == [0x54, 0x45, 0x4D, 0x50])
            let values = withRoot(bytes, framing: framing, identifier: Self.tempID) { t throws in
                [UInt64(try t.uint32(slot: 0)), UInt64(try t.float32(slot: 1).bitPattern),
                 try t.uint64(slot: 2)]
            }
            #expect(try values.get() == [1, 0x41C4_0000, timestamp])
            let wrongID = FileIdentifier(0x54, 0x45, 0x4D, 0x51)
            #expect(failure(withRoot(bytes, framing: framing, identifier: wrongID) { _ in 0 })
                == .invalidFileIdentifier)
        }
    }
}

@Suite("Builder: memory budget")
struct BuilderBudgetTests {
    /// The size of an offset is part of the memory budget (§2.3): callers
    /// keep `InlineArray<K, Offset<Child>>`. 4 bytes on every target.
    @Test("Offset<K> is 4 bytes, 4-aligned, for any marker kind")
    func offsetLayout() {
        #expect(MemoryLayout<Offset<SampleKind>>.size == 4)
        #expect(MemoryLayout<Offset<SampleKind>>.stride == 4)
        #expect(MemoryLayout<Offset<SampleKind>>.alignment == 4)
        #expect(MemoryLayout<Offset<FieldsKind>>.size == 4)
        #expect(MemoryLayout<InlineArray<8, Offset<ItemKind>>>.size == 32)
    }

    @Test("StructBuffer<Size> has size and stride Size: struct vectors slice a span of them by Size")
    func structBufferLayout() {
        #expect(MemoryLayout<StructBuffer<1>>.size == 1 && MemoryLayout<StructBuffer<1>>.stride == 1)
        #expect(MemoryLayout<StructBuffer<3>>.stride == 3)
        #expect(MemoryLayout<StructBuffer<12>>.stride == 12)
        #expect(MemoryLayout<StructBuffer<20>>.stride == 20)
        #expect(MemoryLayout<StructBuffer<512>>.stride == 512)
        #expect(MemoryLayout<InlineArray<3, StructBuffer<12>>>.size == 36)
    }
}

@Suite("Builder: states, failures and reset")
struct BuilderStateTests {
    /// Each operation that is not allowed in a state, as a session body
    /// that reaches the state first.
    typealias Body = @Sendable (inout FlatBufferBuilder<2>) throws(FlatBufferError) -> Void

    static func openTable(_ b: inout FlatBufferBuilder<2>) throws(FlatBufferError) {
        try b.startTable(fieldCount: 2)
    }

    static func finished(_ b: inout FlatBufferBuilder<2>) throws(FlatBufferError) {
        try buildSample(&b)
    }

    static func table(_ b: inout FlatBufferBuilder<2>) throws(FlatBufferError) -> Offset<SampleKind> {
        try b.startTable(fieldCount: 0)
        return try b.endTable(as: SampleKind.self)
    }

    static let wrongSequence: [(String, Body)] = [
        ("add in idle", { b throws(FlatBufferError) in try b.add(slot: 0, value: UInt8(1)) }),
        ("default add in idle", { b throws(FlatBufferError) in try b.add(slot: 0, value: UInt8(1), default: 1) }),
        ("optional add in idle", { b throws(FlatBufferError) in try b.addOptional(slot: 0, value: UInt8?.none) }),
        ("endTable in idle", { b throws(FlatBufferError) in _ = try b.endTable(as: SampleKind.self) }),
        ("addOffset in idle", { b throws(FlatBufferError) in
            let t = try table(&b)
            try b.addOffset(slot: 0, target: t)
        }),
        ("nested startTable", { b throws(FlatBufferError) in
            try openTable(&b)
            try b.startTable(fieldCount: 1)
        }),
        ("finish with an open table", { b throws(FlatBufferError) in
            let t = try table(&b)
            try openTable(&b)
            try b.finish(root: t)
        }),
        ("startTable after finish", { b throws(FlatBufferError) in
            try finished(&b)
            try b.startTable(fieldCount: 1)
        }),
        ("add after finish", { b throws(FlatBufferError) in
            try finished(&b)
            try b.add(slot: 0, value: UInt8(1))
        }),
        ("second finish", { b throws(FlatBufferError) in
            let t = try table(&b)
            try b.finish(root: t)
            try b.finish(root: t)
        }),
        ("startTable after abandon", { b throws(FlatBufferError) in
            b.abandon()
            try b.startTable(fieldCount: 1)
        }),
    ]

    @Test("Wrong call sequences fail with invalidState and block publication",
          arguments: wrongSequence.indices)
    func wrongSequences(index: Int) {
        let (name, body) = Self.wrongSequence[index]
        let run = build(Slots<2>(), capacity: 64, body)
        #expect(run.error == .invalidState, "\(name)")
        #expect(run.state == .failed, "\(name)")
        #expect(run.bytes == nil, "\(name)")
    }

    static let failures: [(String, FlatBufferError, Body)] = [
        ("negative fieldCount", .invalidSlot, { b throws(FlatBufferError) in try b.startTable(fieldCount: -1) }),
        ("fieldCount N + 1", .vtableCapacityExceeded, { b throws(FlatBufferError) in try b.startTable(fieldCount: 3) }),
        ("fieldCount 32766", .objectTooLarge, { b throws(FlatBufferError) in try b.startTable(fieldCount: 32766) }),
        ("slot −1", .invalidSlot, { b throws(FlatBufferError) in
            try openTable(&b)
            try b.add(slot: -1, value: UInt8(1))
        }),
        ("slot = fieldCount", .invalidSlot, { b throws(FlatBufferError) in
            try b.startTable(fieldCount: 1)
            try b.add(slot: 1, value: UInt8(1))
        }),
        ("skipped default still checks the slot", .invalidSlot, { b throws(FlatBufferError) in
            try b.startTable(fieldCount: 1)
            try b.add(slot: 5, value: UInt8(0), default: 0)
        }),
        ("nil optional still checks the slot", .invalidSlot, { b throws(FlatBufferError) in
            try b.startTable(fieldCount: 1)
            try b.addOptional(slot: 5, value: UInt8?.none)
        }),
        ("duplicate slot", .duplicateSlot, { b throws(FlatBufferError) in
            try openTable(&b)
            try b.add(slot: 1, value: UInt8(1))
            try b.add(slot: 1, value: UInt16(2))
        }),
        ("duplicate reference slot", .duplicateSlot, { b throws(FlatBufferError) in
            let t = try table(&b)
            try openTable(&b)
            try b.addOffset(slot: 0, target: t)
            try b.addOffset(slot: 0, target: t)
        }),
        ("buffer full in a field", .bufferTooSmall, { b throws(FlatBufferError) in
            try openTable(&b)
            try b.add(slot: 0, value: UInt64(1))
            try b.add(slot: 1, value: UInt64(1))
            for _ in 0 ..< 100 { _ = try b.endTable(as: SampleKind.self); try openTable(&b) }
        }),
        ("root offset zero", .invalidOffset, { b throws(FlatBufferError) in
            _ = try table(&b)
            try b.finish(root: Offset<SampleKind>(distance: 0))
        }),
        ("root offset beyond the message", .invalidOffset, { b throws(FlatBufferError) in
            let t = try table(&b)
            try b.finish(root: Offset<SampleKind>(distance: t.position + 8))
        }),
        ("misaligned root offset", .invalidOffset, { b throws(FlatBufferError) in
            let t = try table(&b)
            try b.finish(root: Offset<SampleKind>(distance: t.position - 2))
        }),
        ("reference into the open table", .invalidOffset, { b throws(FlatBufferError) in
            try openTable(&b)
            try b.add(slot: 0, value: UInt32(1))
            try b.addOffset(slot: 1, target: Offset<SampleKind>(distance: 4))
        }),
        ("reference from before reset", .invalidOffset, { b throws(FlatBufferError) in
            _ = try table(&b)
            let old = try table(&b)
            b.reset()
            _ = try table(&b)
            try openTable(&b)
            try b.addOffset(slot: 0, target: old)
        }),
    ]

    @Test("Every failure moves to failed; only reset recovers", arguments: failures.indices)
    func failuresBlockPublication(index: Int) {
        let (name, expected, bad) = Self.failures[index]
        let run = build(Slots<2>(), capacity: 64) { b throws(FlatBufferError) in
            do throws(FlatBufferError) {
                try bad(&b)
                Issue.record("\(name): no error")
            } catch {
                #expect(error == expected, "\(name)")
            }
            #expect(b.state == .failed, "\(name)")
            // Nothing is allowed until reset, and nothing is published.
            #expect(throws: FlatBufferError.invalidState) { _ = try b.finishedBytes() }
            #expect(throws: FlatBufferError.invalidState) { try b.startTable(fieldCount: 0) }
            #expect(throws: FlatBufferError.invalidState) { try b.add(slot: 0, value: UInt8(1)) }
            #expect(throws: FlatBufferError.invalidState) { _ = try b.endTable(as: SampleKind.self) }
            #expect(b.state == .failed, "\(name)")
            b.reset()
            #expect(b.state == .idle && b.writer.used == 0, "\(name)")
            try buildSample(&b)
        }
        #expect(run.error == nil, "\(name)")
        #expect(run.bytes == sampleMessage, "\(name)")
    }

    @Test("A failed field write leaves the written bytes untouched")
    func atomicFailure() {
        // Capacity 12: the table so far uses 8 bytes; a UInt64 needs 8 more.
        let run = build(Slots<2>(), capacity: 12) { b throws(FlatBufferError) in
            try Self.openTable(&b)
            try b.add(slot: 0, value: UInt64(0x1122_3344_5566_7788))
            let before = b.writer.used
            do throws(FlatBufferError) {
                try b.add(slot: 1, value: UInt64(1))
            } catch {
                #expect(error == .bufferTooSmall)
            }
            #expect(b.writer.used == before)
            #expect(b.table.slots[1] == 0)
        }
        #expect(run.state == .failed)
        #expect(run.storage[8 ..< 12].allSatisfy { $0 == 0xEE })
        #expect(run.storage[12 ..< 20] == [0x88, 0x77, 0x66, 0x55, 0x44, 0x33, 0x22, 0x11])
    }

    @Test("finishedBytes outside finished does not change the state")
    func finishedBytesReadOnly() {
        let run = build(Slots<2>(), capacity: 64) { b throws(FlatBufferError) in
            #expect(throws: FlatBufferError.invalidState) { _ = try b.finishedBytes() }
            #expect(b.state == .idle)
            try Self.openTable(&b)
            #expect(throws: FlatBufferError.invalidState) { _ = try b.finishedBytes() }
            #expect(b.state == .table)
            _ = try b.endTable(as: SampleKind.self)
            b.reset()
            try buildSample(&b)
        }
        #expect(run.bytes == sampleMessage)
    }

    @Test("abandon blocks publication from every state")
    func abandonEverywhere() {
        for stage in 0 ..< 3 {
            let run = build(Slots<2>(), capacity: 64) { b throws(FlatBufferError) in
                switch stage {
                case 0: break
                case 1: try Self.openTable(&b)
                default: try buildSample(&b)
                }
                b.abandon()
            }
            #expect(run.error == nil)
            #expect(run.state == .failed)
            #expect(run.bytes == nil)
        }
    }

    @Test("reset after finish builds the same message again, with any fill")
    func resetAndRebuild() {
        for fill: UInt8 in [0x00, 0xFF, 0xA5] {
            let run = build(Slots<2>(), capacity: 40, fill: fill) { b throws(FlatBufferError) in
                try buildSample(&b, value: 7)
                b.reset()
                try buildSample(&b)
            }
            #expect(run.bytes == sampleMessage)
        }
    }

    @Test("init refuses a negative N; empty storage cannot hold a table")
    func initLimits() {
        let negative = build(Slots< -1>(), capacity: 8) { _ throws(FlatBufferError) in }
        #expect(negative.error == .vtableCapacityExceeded)
        // An empty storage is a valid builder that cannot hold any table.
        let empty = build(Slots<0>(), capacity: 0) { b throws(FlatBufferError) in
            try b.startTable(fieldCount: 0)
            _ = try b.endTable(as: SampleKind.self)
        }
        #expect(empty.error == .bufferTooSmall)
    }
}
