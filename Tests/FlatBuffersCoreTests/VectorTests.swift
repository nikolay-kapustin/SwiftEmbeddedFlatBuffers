import Testing
@testable import FlatBuffersCore

// Vectors: reading, corruption and writing (§3.4, §4.3).

/// A message whose table slot 0 references a vector block appended at the
/// end. `pad` zero bytes go before the block (0 keeps it 8-aligned).
func vectorMessage(_ block: [UInt8], pad: Int = 0) -> [UInt8] {
    var image = HandTable(slots: [4], objectBytes: 8).image
    let word = Int(image.u32(at: 0)) + 4
    image.bytes += [UInt8](repeating: 0, count: pad)
    let q = image.bytes.count
    image.bytes += block
    image.put(UInt32(q - word), at: word)
    return image.bytes
}

@Suite("Vectors: reading")
struct VectorReadTests {
    @Test("Official fixture: every element kind in order")
    func fixture() throws {
        typealias S = CollSlot
        let result = withRoot(Fixtures.collections, identifier: collectionsID) { t throws in
            guard let u64s = try t.vector(of: UInt64.self, slot: S.u64s),
                  let empty = try t.vector(of: UInt64.self, slot: S.emptyU64s),
                  let f64s = try t.vector(of: Float64.self, slot: S.f64s),
                  let bools = try t.vector(of: Bool.self, slot: S.bools),
                  let items = try t.tableVector(of: CollItemKind.self, slot: S.items)
            else { throw FlatBufferError.missingRequiredField }
            #expect(try (0 ..< 3).map { try u64s.element(at: $0) } == [0, 9_007_199_254_740_993, .max])
            #expect(empty.count == 0 && empty.isEmpty)
            #expect(try f64s.element(at: 0).bitPattern == 0x8000_0000_0000_0000)
            #expect(try (0 ..< 3).map { try bools.element(at: $0) } == [true, false, true])
            // flatc shares one vtable between two items: for one of them it
            // lies after the table (s < 0).
            let after = try (0 ..< items.count).filter { i in
                let item = try items.table(at: i)
                return item.vtablePosition > item.position
            }
            #expect(after.count == 1)
            let second = try items.table(at: 1)
            #expect(try second.uint32(slot: 0) == 2 && second.has(slot: 1) == false)
            for vector in [S.missingVec] {
                if try t.vector(of: Int32.self, slot: vector) != nil { Issue.record("absent vector") }
            }
            for index in [3, -1, Int.max, Int.min] {
                #expect(throws: FlatBufferError.indexOutOfRange) { _ = try u64s.element(at: index) }
            }
            #expect(throws: FlatBufferError.indexOutOfRange) { _ = try empty.element(at: 0) }
            #expect(throws: FlatBufferError.indexOutOfRange) { _ = try items.table(at: 3) }
            return try collectionsSnapshot(t).count
        }
        #expect(try result.get() > 20)
    }

    @Test("Count bounds: largest fitting count, one more, UInt32 extremes")
    func countBounds() throws {
        // Block: [n][8 data bytes]: n ≤ 8 for UInt8, ≤ 4 for UInt16, ≤ 1 for UInt64.
        func read<T: FlatBufferScalar>(_: T.Type, count n: UInt32) -> FlatBufferError? {
            // pad 4: D is 8-aligned, so only the count decides.
            failure(withRoot(vectorMessage(le(UInt64(n), width: 4) + [UInt8](repeating: 7, count: 8), pad: 4)) { t throws in
                try t.vector(of: T.self, slot: 0)?.count
            })
        }
        #expect(read(UInt8.self, count: 8) == nil)
        #expect(read(UInt8.self, count: 9) == .outOfBounds)
        #expect(read(UInt16.self, count: 4) == nil)
        #expect(read(UInt16.self, count: 5) == .outOfBounds)
        #expect(read(UInt64.self, count: 1) == nil)
        #expect(read(UInt64.self, count: 2) == .outOfBounds)
        for n: UInt32 in [0x4000_0000, 0x7FFF_FFFF, 0x8000_0000, .max] {
            #expect(read(UInt8.self, count: n) == .outOfBounds)
            #expect(read(UInt64.self, count: n) == .outOfBounds)
        }
        // n × stride overflows Int (4 × 2⁶² wraps to 0): still outOfBounds.
        for (n, size) in [(UInt32(4), 1 << 62), (1, Int.max & ~3), (2, 1 << 62)] {
            let error = failure(withRoot(vectorMessage(le(UInt64(n), width: 4) + [0, 0, 0, 0], pad: 4)) { t throws in
                try t.structVector(of: Vec3Kind.self, slot: 0, size: size, alignment: 4)?.count
            })
            #expect(error == .outOfBounds, "n \(n) size \(size)")
        }
        // Length word cut short.
        #expect(failure(withRoot(vectorMessage([1, 0])) { t throws in
            try t.vector(of: UInt8.self, slot: 0)?.count
        }) == .outOfBounds)
    }

    @Test("Empty UInt64 vector without 8-byte data alignment is accepted; non-empty is not")
    func emptyUnaligned() throws {
        // The length word lands on a multiple of 8, so D = Q + 4 is not 8-aligned.
        let empty = vectorMessage([0, 0, 0, 0])
        let q = empty.count - 4
        #expect((q + 4) % 8 == 4)
        let count = withRoot(empty) { t throws in try t.vector(of: UInt64.self, slot: 0)?.count }
        #expect(try count.get() == 0)
        let one = vectorMessage([1, 0, 0, 0] + [UInt8](repeating: 1, count: 8))
        #expect(failure(withRoot(one) { t throws in try t.vector(of: UInt64.self, slot: 0)?.count })
            == .invalidAlignment)
        // A 4-aligned UInt32 vector at the same place is fine.
        let words = withRoot(one) { t throws in try t.vector(of: UInt32.self, slot: 0)?.element(at: 0) }
        #expect(try words.get() == 0x0101_0101)
    }

    @Test("Misaligned length word and bad reference elements")
    func badReferences() {
        let misaligned = vectorMessage([1, 0, 0, 0, 0, 0, 0, 0], pad: 2)
        #expect(failure(withRoot(misaligned) { t throws in try t.vector(of: UInt8.self, slot: 0)?.count })
            == .invalidAlignment)
        // [string] with a zero word, a word pointing back to itself + 1, and past the end.
        for word: UInt32 in [0, 1, 3, 0x7FFF_FFFF, .max] {
            let bytes = vectorMessage([1, 0, 0, 0] + le(UInt64(word), width: 4))
            let error = failure(withRoot(bytes) { t throws in
                guard let v = try t.stringVector(slot: 0) else { return 0 }
                return try v.string(at: 0).count
            })
            #expect(error == (word < 4 ? .invalidOffset : .outOfBounds), "word \(word)")
        }
    }

    @Test("Every physical base shift reads the same values", arguments: 0 ..< 8)
    func physicalShift(shift: Int) throws {
        let reference = try withRoot(Fixtures.collections, identifier: collectionsID) { t throws in
            try collectionsSnapshot(t)
        }.get()
        // Same message bytes at physical offset `shift` of a larger array:
        // alignment is relative to the message start, not to the address.
        let storage = [UInt8](repeating: 0xEE, count: shift) + Fixtures.collections
        let span = storage.span.extracting(shift ..< storage.count)
        let root = try BufferReader(span).root(identifier: collectionsID)
        #expect(try collectionsSnapshot(root) == reference)
    }

    @Test("Truncating the fixture never traps; every prefix fails or reads")
    func truncation() {
        for length in 0 ..< Fixtures.collections.count {
            let bytes = Array(Fixtures.collections.prefix(length))
            _ = withRoot(bytes, identifier: collectionsID) { t throws in try collectionsSnapshot(t).count }
        }
        // Single-byte mutations of the fixture: no trap, any outcome.
        var mutated = Fixtures.collections
        for i in mutated.indices {
            for value: UInt8 in [0x00, 0x01, 0x7F, 0x80, 0xFF] {
                let old = mutated[i]
                mutated[i] = value
                _ = withRoot(mutated, identifier: collectionsID) { t throws in try collectionsSnapshot(t).count }
                mutated[i] = old
            }
        }
    }
}

@Suite("Vectors: writing")
struct VectorWriteTests {
    @Test("§4.3 example: two UInt64 at used = 6 → pad 2, data at 24, length at 28")
    func specExample() {
        let run = build(Slots<1>(), capacity: 64) { b throws(FlatBufferError) in
            try b.writer.pushZeros(6)
            let v = try b.createVector([UInt64(1), 2].span)
            #expect(v.position == 28)
            #expect(b.writer.used == 28)
        }
        #expect(run.error == nil)
        // Bytes from the end: 6 old, 2 pad, 16 data, 4 length.
        let tail = Array(run.storage[8 + 64 - 28 ..< 8 + 64 - 6])
        #expect(tail == [2, 0, 0, 0] + le(1, width: 8) + le(2, width: 8) + [0, 0])
    }

    static func roundTrip<T: FlatBufferScalar & Equatable>(_ values: [T]) throws -> [T] {
        let run = build(Slots<1>(), capacity: 256) { b throws(FlatBufferError) in
            let v = try b.createVector(values.span)
            try b.startTable(fieldCount: 1)
            try b.addOffset(slot: 0, target: v)
            try b.finish(root: try b.endTable(as: SampleKind.self))
        }
        let bytes = try #require(run.bytes)
        return try withRoot(bytes) { t throws in
            guard let v = try t.vector(of: T.self, slot: 0) else { throw FlatBufferError.missingRequiredField }
            return try (0 ..< v.count).map { try v.element(at: $0) }
        }.get()
    }

    @Test("Scalar vectors of length 0, 1 and several keep order and bits")
    func scalarVectors() throws {
        #expect(try Self.roundTrip([UInt8]()) == [])
        #expect(try Self.roundTrip([UInt8(9)]) == [9])
        #expect(try Self.roundTrip([Int8.min, -1, 0, .max]) == [Int8.min, -1, 0, .max])
        #expect(try Self.roundTrip([true, false, true]) == [true, false, true])
        #expect(try Self.roundTrip([Int16.min, .max]) == [Int16.min, .max])
        #expect(try Self.roundTrip([UInt32.max, 0, 1]) == [UInt32.max, 0, 1])
        #expect(try Self.roundTrip([Int64.min, .max]) == [Int64.min, .max])
        #expect(try Self.roundTrip([UInt64]()) == [])
        #expect(try Self.roundTrip([UInt64(9_007_199_254_740_993), .max]) == [9_007_199_254_740_993, .max])
        let floats = try Self.roundTrip([Float32(-0.0), .infinity, Float32(bitPattern: 0x7FC0_0001)])
        #expect(floats.map(\.bitPattern) == [0x8000_0000, 0x7F80_0000, 0x7FC0_0001])
        let doubles = try Self.roundTrip([-0.0, 1.5, .leastNonzeroMagnitude])
        #expect(doubles.map(\.bitPattern) == [0x8000_0000_0000_0000, 0x3FF8_0000_0000_0000, 1])
    }

    @Test("String and table vectors from earlier objects, in order")
    func referenceVectors() throws {
        let run = build(Slots<2>(), capacity: 256) { b throws(FlatBufferError) in
            let a = try b.createString(utf8("a").span)
            let empty = try b.createString([UInt8]().span)
            var tables: [Offset<CollItemKind>] = []
            for id in [UInt32(7), 8, 9] {
                try b.startTable(fieldCount: 2)
                try b.add(slot: 0, value: id)
                tables.append(try b.endTable(as: CollItemKind.self))
            }
            let strings = try b.createStringVector([a, empty, a].span)
            let items = try b.createTableVector(tables.span)
            let none = try b.createTableVector([Offset<CollItemKind>]().span)
            try b.startTable(fieldCount: 2)
            try b.addOffset(slot: 0, target: strings)
            try b.addOffset(slot: 1, target: items)
            _ = none
            try b.finish(root: try b.endTable(as: SampleKind.self))
        }
        let bytes = try #require(run.bytes)
        let values = withRoot(bytes) { t throws in
            guard let s = try t.stringVector(slot: 0),
                  let items = try t.tableVector(of: CollItemKind.self, slot: 1)
            else { throw FlatBufferError.missingRequiredField }
            let strings = try (0 ..< s.count).map { array(try s.string(at: $0)) }
            let ids = try (0 ..< items.count).map { try items.table(at: $0).uint32(slot: 0) }
            return (strings, ids)
        }
        let (strings, ids) = try values.get()
        #expect(strings == [utf8("a"), [], utf8("a")])
        #expect(ids == [7, 8, 9])
    }

    @Test("Bad reference targets are refused before any byte is written")
    func badTargets() {
        for distance in [0, 2, 1000] {
            let run = build(Slots<1>(), capacity: 64) { b throws(FlatBufferError) in
                let s = try b.createString(utf8("x").span)
                let used = b.writer.used
                do throws(FlatBufferError) {
                    _ = try b.createStringVector([s, Offset<StringRef>(distance: distance)].span)
                } catch {
                    #expect(b.writer.used == used)
                    throw error
                }
            }
            #expect(run.error == .invalidOffset, "distance \(distance)")
            #expect(run.state == .failed)
        }
    }

    @Test("Internal union path writes a zero word for an absent element")
    func absentElement() throws {
        let run = build(Slots<1>(), capacity: 64) { b throws(FlatBufferError) in
            let s = try b.createString(utf8("x").span)
            let d = try b.writeReferenceVector([s, Offset<StringRef>(distance: 0)].span, allowAbsent: true)
            #expect(d == b.writer.used)
        }
        #expect(run.error == nil)
        // From the end: string (8), vector [2][word → s][0].
        let vector = Array(run.storage[8 + 64 - 20 ..< 8 + 64 - 8])
        #expect(vector == [2, 0, 0, 0, 8, 0, 0, 0, 0, 0, 0, 0])
    }

    @Test("Vectors need the idle state and enough space")
    func stateAndSpace() {
        let inTable = build(Slots<1>(), capacity: 64) { b throws(FlatBufferError) in
            try b.startTable(fieldCount: 1)
            _ = try b.createVector([UInt8(1)].span)
        }
        #expect(inTable.error == .invalidState && inTable.state == .failed)
        // 3 × UInt32 + length = 16 bytes.
        let exact = build(Slots<1>(), capacity: 16) { b throws(FlatBufferError) in
            _ = try b.createVector([UInt32(1), 2, 3].span)
        }
        #expect(exact.error == nil && exact.used == 16)
        let short = build(Slots<1>(), capacity: 15) { b throws(FlatBufferError) in
            _ = try b.createVector([UInt32(1), 2, 3].span)
        }
        #expect(short.error == .bufferTooSmall && short.used == 0 && short.state == .failed)
    }
}
