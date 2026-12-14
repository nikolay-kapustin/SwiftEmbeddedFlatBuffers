import Testing
@testable import FlatBuffersCore

// Inline structs: StructBuffer, table fields, struct vectors (Q16 option A).

@Suite("Structs: StructBuffer")
struct StructBufferTests {
    @Test("Size must be positive; the buffer starts all zero")
    func creation() throws {
        #expect(throws: FlatBufferError.outOfBounds) { _ = try StructBuffer<0>() }
        #expect(throws: FlatBufferError.outOfBounds) { _ = try StructBuffer< -4>() }
        let buffer = try StructBuffer<12>()
        #expect(array(buffer.bytes) == [UInt8](repeating: 0, count: 12))
        #expect(StructBuffer<12>.size == 12)
    }

    @Test("{a:ubyte, b:uint, c:ushort}: offsets 0, 4, 8, zero padding (§2.2)")
    func mixedLayout() throws {
        var m = try StructBuffer<12>()
        try m.store(UInt8(0xAA), at: 0)
        try m.store(UInt32(0x1122_3344), at: 4)
        try m.store(UInt16(0x5566), at: 8)
        #expect(array(m.bytes) == [0xAA, 0, 0, 0, 0x44, 0x33, 0x22, 0x11, 0x66, 0x55, 0, 0])
        #expect(try m.load(UInt32.self, at: 4) == 0x1122_3344)
    }

    @Test("store checks range before alignment and writes nothing on error")
    func storeErrors() throws {
        var m = try StructBuffer<12>()
        try m.store(UInt32(0xFFFF_FFFF), at: 8)
        let before = array(m.bytes)
        #expect(throws: FlatBufferError.outOfBounds) { try m.store(UInt32(1), at: 10) }   // past end and misaligned
        #expect(throws: FlatBufferError.outOfBounds) { try m.store(UInt64(1), at: 8) }
        #expect(throws: FlatBufferError.outOfBounds) { try m.store(UInt8(1), at: 12) }
        #expect(throws: FlatBufferError.outOfBounds) { try m.store(UInt8(1), at: -1) }
        #expect(throws: FlatBufferError.invalidAlignment) { try m.store(UInt32(1), at: 2) }
        #expect(throws: FlatBufferError.invalidAlignment) { try m.store(UInt16(1), at: 1) }
        #expect(throws: FlatBufferError.outOfBounds) { try m.storeBytes([1, 2, 3, 4, 5].span, at: 8) }
        #expect(array(m.bytes) == before)
        try m.storeBytes([1, 2, 3, 4].span, at: 8)
        #expect(Array(array(m.bytes)[8...]) == [1, 2, 3, 4])
        m.clear()
        #expect(array(m.bytes) == [UInt8](repeating: 0, count: 12))
    }
}

@Suite("Structs: reading")
struct StructReadTests {
    @Test("Official fixture: Mixed, Nested with array, Wide aligned to 16")
    func fixture() throws {
        typealias S = CollSlot
        let result = withRoot(Fixtures.collections, identifier: collectionsID) { t throws in
            guard let wide = try t.structField(slot: S.wide, size: 16, alignment: 16),
                  let nested = try t.structField(slot: S.nested, size: 20, alignment: 4)
            else { throw FlatBufferError.missingRequiredField }
            #expect(try wide.scalar(UInt64.self, at: 0) == .max && wide.scalar(Int8.self, at: 8) == .min)
            let m = try nested.nested(at: 0, size: 12, alignment: 4)
            #expect(try m.scalar(UInt32.self, at: 4) == 2)
            #expect(try (0 ..< 3).map { try nested.scalar(UInt16.self, at: 14 + 2 * $0) } == [10, 20, 30])
            // Struct field accessor errors.
            #expect(throws: FlatBufferError.outOfBounds) { _ = try nested.scalar(UInt16.self, at: 20) }
            #expect(throws: FlatBufferError.invalidAlignment) { _ = try nested.scalar(UInt16.self, at: 13) }
            #expect(throws: FlatBufferError.outOfBounds) { _ = try nested.nested(at: 12, size: 12, alignment: 4) }
            #expect(throws: FlatBufferError.invalidAlignment) { _ = try nested.nested(at: 2, size: 4, alignment: 4) }
            // Layout constants are validated.
            #expect(throws: FlatBufferError.outOfBounds) { _ = try t.structField(slot: S.mixed, size: 0, alignment: 4) }
            #expect(throws: FlatBufferError.invalidAlignment) { _ = try t.structField(slot: S.mixed, size: 12, alignment: 3) }
            #expect(throws: FlatBufferError.invalidAlignment) { _ = try t.structField(slot: S.mixed, size: 10, alignment: 4) }
            if try t.structField(slot: S.missing, size: 4, alignment: 4) != nil { Issue.record("absent") }
            return wide.bytes.withUnsafeBufferPointer { w in
                t.bytes.withUnsafeBufferPointer { m in w.baseAddress! - m.baseAddress! }
            }
        }
        #expect(try result.get() % 16 == 0)
    }

    @Test("A struct larger than the table object is invalidVTable")
    func structBeyondObject() {
        // objectBytes 8: a 12-byte struct at f = 4 crosses the object end.
        let bytes = HandTable(slots: [4], objectBytes: 8).bytes
        #expect(failure(withRoot(bytes) { t throws in
            try t.structField(slot: 0, size: 12, alignment: 4)?.size
        }) == .invalidVTable)
    }

    @Test("Struct vectors: stride with trailing padding, order, 16-byte alignment")
    func vectors() throws {
        let result = withRoot(Fixtures.collections, identifier: collectionsID) { t throws in
            guard let padded = try t.structVector(of: PaddedKind.self, slot: CollSlot.padded, size: 8, alignment: 4),
                  let wides = try t.structVector(of: WideKind.self, slot: CollSlot.wides, size: 16, alignment: 16)
            else { throw FlatBufferError.missingRequiredField }
            #expect(padded.stride == 8 && padded.count == 3)
            let values = try (0 ..< 3).map { i in
                let e = try padded.structElement(at: i)
                return [try e.scalar(UInt32.self, at: 0), UInt32(try e.scalar(UInt8.self, at: 4))]
            }
            #expect(values == [[1, 2], [3, 4], [5, 6]])
            #expect(wides.start % 16 == 0)
            #expect(throws: FlatBufferError.indexOutOfRange) { _ = try wides.structElement(at: 2) }
            return try wides.structElement(at: 1).scalar(Int8.self, at: 8)
        }
        #expect(try result.get() == -2)
    }
}

@Suite("Structs: writing")
struct StructWriteTests {
    static func mixed() throws(FlatBufferError) -> StructBuffer<12> {
        var m = try StructBuffer<12>()
        try m.store(UInt8(0xFF), at: 0)
        try m.store(UInt32.max, at: 4)
        try m.store(UInt16.max, at: 8)
        return m
    }

    @Test("addStruct copies exactly Size bytes, aligned, and reads back")
    func tableField() throws {
        let run = build(Slots<3>(), capacity: 128) { b throws(FlatBufferError) in
            var m = try Self.mixed()
            var w = try StructBuffer<16>()
            try w.store(UInt64(7), at: 0)
            try b.startTable(fieldCount: 3)
            try b.add(slot: 2, value: UInt8(1))
            try b.addStruct(slot: 0, buffer: &m, alignment: 4)
            try b.addStruct(slot: 1, buffer: &w, alignment: 16)
            try b.finish(root: try b.endTable(as: SampleKind.self))
        }
        let bytes = try #require(run.bytes)
        #expect(bytes.count % 16 == 0)
        let read = withRoot(bytes) { t throws in
            guard let m = try t.structField(slot: 0, size: 12, alignment: 4),
                  let w = try t.structField(slot: 1, size: 16, alignment: 16)
            else { throw FlatBufferError.missingRequiredField }
            return (array(m.bytes), try w.scalar(UInt64.self, at: 0))
        }
        let (m, w) = try read.get()
        #expect(m == [0xFF, 0, 0, 0, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0, 0])
        #expect(w == 7)
    }

    typealias Body = @Sendable (inout FlatBufferBuilder<2>) throws(FlatBufferError) -> Void

    static let failures: [(String, FlatBufferError, Body)] = [
        ("alignment not a power of two", .invalidAlignment, { b throws(FlatBufferError) in
            try b.startTable(fieldCount: 2)
            do { var m = try mixed(); try b.addStruct(slot: 0, buffer: &m, alignment: 3) }
        }),
        ("size not a multiple of alignment", .invalidAlignment, { b throws(FlatBufferError) in
            try b.startTable(fieldCount: 2)
            do { var m = try mixed(); try b.addStruct(slot: 0, buffer: &m, alignment: 8) }
        }),
        ("duplicate slot", .duplicateSlot, { b throws(FlatBufferError) in
            try b.startTable(fieldCount: 2)
            do { var m = try mixed(); try b.addStruct(slot: 0, buffer: &m, alignment: 4) }
            try b.add(slot: 0, value: UInt8(1))
        }),
        ("struct outside a table", .invalidState, { b throws(FlatBufferError) in
            do { var m = try mixed(); try b.addStruct(slot: 0, buffer: &m, alignment: 4) }
        }),
        ("extra element", .invalidState, { b throws(FlatBufferError) in
            try b.startStructVector(count: 1, size: 12, alignment: 4)
            do { var m = try mixed(); try b.appendStruct(&m) }
            do { var m = try mixed(); try b.appendStruct(&m) }
        }),
        ("early end", .invalidState, { b throws(FlatBufferError) in
            try b.startStructVector(count: 2, size: 12, alignment: 4)
            do { var m = try mixed(); try b.appendStruct(&m) }
            _ = try b.endStructVector(as: Vec3Kind.self)
        }),
        ("element of another size", .outOfBounds, { b throws(FlatBufferError) in
            try b.startStructVector(count: 1, size: 16, alignment: 4)
            do { var m = try mixed(); try b.appendStruct(&m) }
        }),
        ("table while a vector is open", .invalidState, { b throws(FlatBufferError) in
            try b.startStructVector(count: 1, size: 12, alignment: 4)
            try b.startTable(fieldCount: 0)
        }),
        ("finish while a vector is open", .invalidState, { b throws(FlatBufferError) in
            try b.startTable(fieldCount: 0)
            let t = try b.endTable(as: SampleKind.self)
            try b.startStructVector(count: 0, size: 12, alignment: 4)
            try b.finish(root: t)
        }),
        ("append outside a vector", .invalidState, { b throws(FlatBufferError) in
            do { var m = try mixed(); try b.appendStruct(&m) }
        }),
        ("struct vector inside a table", .invalidState, { b throws(FlatBufferError) in
            try b.startTable(fieldCount: 1)
            try b.startStructVector(count: 1, size: 12, alignment: 4)
        }),
        ("negative count", .outOfBounds, { b throws(FlatBufferError) in
            try b.startStructVector(count: -1, size: 12, alignment: 4)
        }),
        ("count × size overflows", .arithmeticOverflow, { b throws(FlatBufferError) in
            try b.startStructVector(count: .max / 2, size: 12, alignment: 4)
        }),
        ("vector does not fit", .bufferTooSmall, { b throws(FlatBufferError) in
            try b.startStructVector(count: 100, size: 12, alignment: 4)
        }),
    ]

    @Test("Struct errors fail the builder; reset recovers", arguments: failures.indices)
    func failuresBlockPublication(index: Int) {
        let (name, expected, bad) = Self.failures[index]
        let run = build(Slots<2>(), capacity: 256) { b throws(FlatBufferError) in
            do throws(FlatBufferError) {
                try bad(&b)
                Issue.record("\(name): no error")
            } catch {
                #expect(error == expected, "\(name)")
            }
            #expect(b.state == .failed, "\(name)")
            #expect(throws: FlatBufferError.invalidState) { _ = try b.finishedBytes() }
            b.reset()
            try buildSample(&b)
        }
        #expect(run.bytes == sampleMessage, "\(name)")
    }

    /// A buffer filled with a distinct byte at every position.
    static func pattern<let Size: Int>(_: StructBuffer<Size>.Type, seed: UInt8) throws(FlatBufferError) -> StructBuffer<Size> {
        var buffer = try StructBuffer<Size>()
        var i = 0
        while i < Size {
            try buffer.store(UInt8(truncatingIfNeeded: i) &+ seed, at: i)
            i += 1
        }
        return buffer
    }

    @Test("inout buffers are only read: unchanged after success and after every error")
    func buffersAreOnlyRead() throws {
        // (state setup, call, expected error) for addStruct and appendStruct.
        typealias Call = (inout FlatBufferBuilder<2>, inout StructBuffer<12>) throws(FlatBufferError) -> Void
        let cases: [(String, FlatBufferError?, Call)] = [
            ("addStruct ok", nil, { b, m throws(FlatBufferError) in
                try b.startTable(fieldCount: 2)
                try b.addStruct(slot: 0, buffer: &m, alignment: 4)
            }),
            ("addStruct duplicate", .duplicateSlot, { b, m throws(FlatBufferError) in
                try b.startTable(fieldCount: 2)
                try b.addStruct(slot: 0, buffer: &m, alignment: 4)
                try b.addStruct(slot: 0, buffer: &m, alignment: 4)
            }),
            ("addStruct alignment", .invalidAlignment, { b, m throws(FlatBufferError) in
                try b.startTable(fieldCount: 2)
                try b.addStruct(slot: 1, buffer: &m, alignment: 8)
            }),
            ("addStruct outside table", .invalidState, { b, m throws(FlatBufferError) in
                try b.addStruct(slot: 0, buffer: &m, alignment: 4)
            }),
            ("appendStruct ok", nil, { b, m throws(FlatBufferError) in
                try b.startStructVector(count: 2, size: 12, alignment: 4)
                try b.appendStruct(&m)
                try b.appendStruct(&m)
                _ = try b.endStructVector(as: Vec3Kind.self)
            }),
            ("appendStruct extra", .invalidState, { b, m throws(FlatBufferError) in
                try b.startStructVector(count: 1, size: 12, alignment: 4)
                try b.appendStruct(&m)
                try b.appendStruct(&m)
            }),
            ("appendStruct size", .outOfBounds, { b, m throws(FlatBufferError) in
                try b.startStructVector(count: 1, size: 8, alignment: 4)
                try b.appendStruct(&m)
            }),
        ]
        for (name, expected, call) in cases {
            let reference = try Self.pattern(StructBuffer<12>.self, seed: 0x40)
            var m = reference
            let run = build(Slots<2>(), capacity: 128) { b throws(FlatBufferError) in try call(&b, &m) }
            #expect(run.error == expected, "\(name)")
            #expect(array(m.bytes) == array(reference.bytes), "\(name): buffer changed")
        }
        // Too little space for the field.
        let reference = try Self.pattern(StructBuffer<12>.self, seed: 0x80)
        var m = reference
        let short = build(Slots<1>(), capacity: 11) { b throws(FlatBufferError) in
            try b.startTable(fieldCount: 1)
            try b.addStruct(slot: 0, buffer: &m, alignment: 4)
        }
        #expect(short.error == .bufferTooSmall)
        #expect(array(m.bytes) == array(reference.bytes))
    }

    @Test("createStructVector reads each element in place and leaves them unchanged")
    func createStructVectorInPlace() throws {
        let elements = [
            try Self.pattern(StructBuffer<12>.self, seed: 0x10),
            try Self.pattern(StructBuffer<12>.self, seed: 0x20),
            try Self.pattern(StructBuffer<12>.self, seed: 0x30),
        ]
        let before = elements.map { array($0.bytes) }
        let run = build(Slots<1>(), capacity: 128) { b throws(FlatBufferError) in
            let v = try b.createStructVector(elements.span, alignment: 4, as: Vec3Kind.self)
            try b.startTable(fieldCount: 1)
            try b.addOffset(slot: 0, target: v)
            try b.finish(root: try b.endTable(as: SampleKind.self))
        }
        let bytes = try #require(run.bytes)
        let read = withRoot(bytes) { t throws in
            guard let v = try t.structVector(of: Vec3Kind.self, slot: 0, size: 12, alignment: 4)
            else { throw FlatBufferError.missingRequiredField }
            return try (0 ..< v.count).map { array(try v.structElement(at: $0).bytes) }
        }
        #expect(try read.get() == before)
        #expect(elements.map { array($0.bytes) } == before)
        // A failing vector (no space) leaves the elements unchanged too.
        let short = build(Slots<1>(), capacity: 39) { b throws(FlatBufferError) in
            _ = try b.createStructVector(elements.span, alignment: 4, as: Vec3Kind.self)
        }
        #expect(short.error == .bufferTooSmall)
        #expect(elements.map { array($0.bytes) } == before)
    }

    @Test("A store error before any builder call leaves the builder usable")
    func storeErrorIsLocal() {
        let run = build(Slots<1>(), capacity: 64) { b throws(FlatBufferError) in
            var m = try StructBuffer<4>()
            #expect(throws: FlatBufferError.outOfBounds) { try m.store(UInt64(1), at: 0) }
            #expect(b.state == .idle)
            try buildSample(&b)
        }
        #expect(run.bytes == sampleMessage)
    }

    @Test("Struct vectors of length 0, 1 and several, one reused buffer")
    func vectorLengths() throws {
        for count in [0, 1, 5] {
            let run = build(Slots<1>(), capacity: 256) { b throws(FlatBufferError) in
                var e = try StructBuffer<8>()
                try b.startStructVector(count: count, size: 8, alignment: 4)
                var i = count
                while i > 0 {  // last element first
                    i -= 1
                    e.clear()
                    try e.store(UInt32(100 + i), at: 0)
                    try e.store(UInt8(i), at: 4)
                    try b.appendStruct(&e)
                }
                let v = try b.endStructVector(as: PaddedKind.self)
                try b.startTable(fieldCount: 1)
                try b.addOffset(slot: 0, target: v)
                try b.finish(root: try b.endTable(as: SampleKind.self))
            }
            let bytes = try #require(run.bytes)
            let elements = withRoot(bytes) { t throws in
                guard let v = try t.structVector(of: PaddedKind.self, slot: 0, size: 8, alignment: 4)
                else { throw FlatBufferError.missingRequiredField }
                return try (0 ..< v.count).map { array(try v.structElement(at: $0).bytes) }
            }
            let expected = (0 ..< count).map { i in le(UInt64(100 + i), width: 4) + [UInt8(i), 0, 0, 0] }
            #expect(try elements.get() == expected, "count \(count)")
        }
    }

    @Test("One byte short for a struct vector or field: bufferTooSmall, nothing written")
    func capacity() {
        // 2 × 12 + 4 = 28 bytes.
        let exact = build(Slots<1>(), capacity: 28) { b throws(FlatBufferError) in
            try b.startStructVector(count: 2, size: 12, alignment: 4)
            do { var m = try Self.mixed(); try b.appendStruct(&m) }
            do { var m = try Self.mixed(); try b.appendStruct(&m) }
            _ = try b.endStructVector(as: Vec3Kind.self)
        }
        #expect(exact.error == nil && exact.used == 28)
        let short = build(Slots<1>(), capacity: 27) { b throws(FlatBufferError) in
            try b.startStructVector(count: 2, size: 12, alignment: 4)
        }
        #expect(short.error == .bufferTooSmall && short.used == 0 && short.state == .failed)
        let field = build(Slots<1>(), capacity: 11) { b throws(FlatBufferError) in
            try b.startTable(fieldCount: 1)
            do { var m = try Self.mixed(); try b.addStruct(slot: 0, buffer: &m, alignment: 4) }
        }
        #expect(field.error == .bufferTooSmall && field.used == 0)
    }
}

@Suite("Collections: rebuilt by the Swift builder")
struct CollectionsRebuildTests {
    @Test("Same values as flatc's collections.bin")
    func sameValues() throws {
        let run = build(Slots<20>(), capacity: 1024) { b throws(FlatBufferError) in
            try buildCollections(&b)
        }
        let ours = try #require(run.bytes)
        let mine = try withRoot(ours, identifier: collectionsID) { t throws in try collectionsSnapshot(t) }.get()
        let theirs = try withRoot(Fixtures.collections, identifier: collectionsID) { t throws in
            try collectionsSnapshot(t)
        }.get()
        #expect(mine == theirs)
        #expect(ours.count % 16 == 0)
    }

    @Test("Exact capacity, one byte short and surplus with different fills")
    func capacities() throws {
        let reference = try #require(build(Slots<20>(), capacity: 1024) { b throws(FlatBufferError) in
            try buildCollections(&b)
        }.bytes)
        let exact = reference.count
        for fill: UInt8 in [0x00, 0xFF, 0xA5] {
            for capacity in [exact, exact + 1, exact + 15, exact + 100] {
                let run = build(Slots<20>(), capacity: capacity, fill: fill) { b throws(FlatBufferError) in
                    try buildCollections(&b)
                }
                #expect(run.bytes == reference, "capacity \(capacity) fill \(fill)")
            }
            let short = build(Slots<20>(), capacity: exact - 1, fill: fill) { b throws(FlatBufferError) in
                try buildCollections(&b)
            }
            #expect(short.error == .bufferTooSmall && short.bytes == nil)
        }
    }
}
