import Testing
@testable import FlatBuffersCore

// Table layout of the builder: vtable, slots, body limits, defaults and the
// official fixtures rebuilt from the same data (§4.4).

@Suite("Table layout: vtable and slots")
struct TableSlotLayoutTests {
    @Test("Empty table: vtable 04 00 04 00, identical to flatc fields_empty.bin")
    func emptyTable() {
        for fieldCount in [0, 15] {
            let run = build(Slots<15>(), capacity: 64) { b throws(FlatBufferError) in
                try b.startTable(fieldCount: fieldCount)
                let root = try b.endTable(as: FieldsKind.self)
                try b.finish(root: root, identifier: fieldsID)
            }
            #expect(run.bytes == Fixtures.fieldsEmpty, "fieldCount \(fieldCount)")
        }
    }

    @Test("Gaps in the middle stay zero, trailing absent slots are dropped")
    func gaps() throws {
        let run = build(Slots<5>(), capacity: 64) { b throws(FlatBufferError) in
            try b.startTable(fieldCount: 5)
            try b.add(slot: 3, value: UInt16(0xBBBB))
            try b.add(slot: 0, value: UInt8(0xAA))
            let root = try b.endTable(as: ItemKind.self)
            try b.finish(root: root)
        }
        let bytes = try #require(run.bytes)
        #expect(bytes == [
            0x10, 0x00, 0x00, 0x00,                          // root T = 16
            0x0C, 0x00, 0x08, 0x00,                          // vBytes 12, objectBytes 8
            0x05, 0x00, 0x00, 0x00, 0x00, 0x00, 0x06, 0x00,  // slots 0…3
            0x0C, 0x00, 0x00, 0x00,                          // s = 12
            0x00, 0xAA, 0xBB, 0xBB,                          // pad, u8, u16
        ])
        let present = withRoot(bytes) { t throws in
            try (0 ..< 6).map { try t.has(slot: $0) }
        }
        #expect(try present.get() == [true, false, false, true, false, false])
    }

    @Test("fieldCount 0, N and N + 1")
    func fieldCountLimits() throws {
        let zero = build(Slots<0>(), capacity: 32) { b throws(FlatBufferError) in
            try b.startTable(fieldCount: 0)
            let root = try b.endTable(as: ItemKind.self)
            try b.finish(root: root)
        }
        #expect(zero.bytes == [0x08, 0, 0, 0, 0x04, 0, 0x04, 0, 0x04, 0, 0, 0])

        let full = build(Slots<4>(), capacity: 64) { b throws(FlatBufferError) in
            try b.startTable(fieldCount: 4)
            try b.add(slot: 3, value: UInt8(1))
            let root = try b.endTable(as: ItemKind.self)
            try b.finish(root: root)
        }
        #expect(full.error == nil)
        #expect(try withRoot(full.bytes ?? []) { t throws in t.slotCount }.get() == 4)

        let over = build(Slots<4>(), capacity: 64) { b throws(FlatBufferError) in
            try b.startTable(fieldCount: 5)
        }
        #expect(over.error == .vtableCapacityExceeded)
        #expect(over.used == 0)
    }

    @Test("vtable size arithmetic at 32765 and 32766 slots")
    func vtableArithmetic() throws {
        #expect(try TableBuilder<0>.vtableByteCount(slotCount: 0) == 4)
        #expect(try TableBuilder<0>.vtableByteCount(slotCount: 32765) == 65534)
        #expect(throws: FlatBufferError.objectTooLarge) {
            try TableBuilder<0>.vtableByteCount(slotCount: 32766)
        }
        #expect(throws: FlatBufferError.objectTooLarge) {
            try TableBuilder<0>.vtableByteCount(slotCount: .max)
        }
        #expect(throws: FlatBufferError.invalidSlot) {
            try TableBuilder<0>.vtableByteCount(slotCount: -1)
        }
    }

    @Test("A real table with 32765 slots; 32766 is refused (host only)")
    func largestVTable() throws {
        let last = FlatBufferLimits.maxVTableSlots - 1
        // 4 × 32766 bytes of slots: run on a thread with a large stack.
        nonisolated(unsafe) var tooMany: FlatBufferError?
        nonisolated(unsafe) var run: BuildRun?
        onLargeStack {
            run = build(Slots<32766>(), capacity: 70_000) { b throws(FlatBufferError) in
                do throws(FlatBufferError) {
                    try b.startTable(fieldCount: 32766)
                } catch {
                    tooMany = error
                }
                b.reset()
                try b.startTable(fieldCount: 32765)
                try b.add(slot: last, value: UInt8(0x5A))
                let root = try b.endTable(as: ItemKind.self)
                try b.finish(root: root)
            }
        }
        #expect(tooMany == .objectTooLarge)
        let bytes = try #require(run?.bytes)
        let read = withRoot(bytes) { t throws in
            (t.vtableLength, t.slotCount, try t.uint8(slot: last), try t.has(slot: 0))
        }
        let (vBytes, slots, value, first) = try read.get()
        #expect(vBytes == 65534 && slots == 32765 && value == 0x5A && !first)
    }

    @Test("Table body of 65535 bytes is accepted, 65536 is objectTooLarge")
    func bodyLimit() throws {
        // 8190 UInt64 fields fill 65520 bytes from a 8-aligned start; UInt8
        // fields and a leading pad byte place the soffset word exactly.
        func fill(_ b: inout FlatBufferBuilder<8200>, bytes: Int) throws(FlatBufferError) {
            var slot = 0
            while slot < 8190 {
                try b.add(slot: slot, value: UInt64(slot + 1))
                slot += 1
            }
            for _ in 0 ..< bytes {
                try b.add(slot: slot, value: UInt8(0x77))
                slot += 1
            }
        }
        let accepted = build(Slots<8200>(), capacity: 90_000) { b throws(FlatBufferError) in
            try b.writer.pushZeros(1)  // startUsed = 1: an odd body size is reachable
            try b.startTable(fieldCount: 8200)
            try fill(&b, bytes: 1)
            let root = try b.endTable(as: ItemKind.self)
            try b.finish(root: root)
        }
        let bytes = try #require(accepted.bytes)
        let read = withRoot(bytes) { t throws in
            (t.objectLength, try t.uint64(slot: 0), try t.uint64(slot: 8189), try t.uint8(slot: 8190))
        }
        let (objectBytes, first, last, tail) = try read.get()
        #expect(objectBytes == 65535 && first == 1 && last == 8190 && tail == 0x77)

        let refused = build(Slots<8200>(), capacity: 90_000) { b throws(FlatBufferError) in
            try b.startTable(fieldCount: 8200)
            try fill(&b, bytes: 9)
            let used = b.writer.used
            do throws(FlatBufferError) {
                _ = try b.endTable(as: ItemKind.self)
            } catch {
                #expect(b.writer.used == used)  // nothing written before the check
                throw error
            }
        }
        #expect(refused.error == .objectTooLarge)
        #expect(refused.state == .failed)
    }

    @Test("Every table gets its own vtable, even when identical (no dedup in v1)")
    func noVTableSharing() throws {
        let run = build(Slots<15>(), capacity: 256) { b throws(FlatBufferError) in
            try buildFieldsValues(&b)
        }
        let bytes = try #require(run.bytes)
        let positions = withRoot(bytes, identifier: fieldsID) { t throws in
            let child = try t.requiredTable(slot: FieldsSlot.child)
            let other = try t.requiredTable(slot: FieldsSlot.other)
            return [child.vtablePosition, other.vtablePosition, t.vtablePosition]
        }
        let vtables = try positions.get()
        #expect(Set(vtables).count == 3)
    }
}

@Suite("Table layout: defaults and optionals")
struct TableDefaultsTests {
    @Test("Default comparison is bitwise: −0, NaN payloads and Bool")
    func bitwiseDefaults() throws {
        let quiet = Float32(bitPattern: 0x7FC0_0000)
        let payload = Float32(bitPattern: 0x7FC0_0001)
        let run = build(Slots<12>(), capacity: 128) { b throws(FlatBufferError) in
            try b.startTable(fieldCount: 12)
            try b.add(slot: 0, value: UInt32(5), default: 5)             // skipped
            try b.add(slot: 1, value: -0.0 as Float32, default: 0)        // written
            try b.add(slot: 2, value: -0.0 as Float64, default: 0)        // written
            try b.add(slot: 3, value: quiet, default: quiet)              // skipped
            try b.add(slot: 4, value: payload, default: quiet)            // written
            try b.add(slot: 5, value: true, default: true)                // skipped
            try b.add(slot: 6, value: false, default: true)               // written
            try b.add(slot: 7, value: Int8(-1), default: -1)              // skipped
            try b.add(slot: 8, value: UInt16(0))                          // forced
            try b.addOptional(slot: 9, value: UInt32?.some(0))            // present
            try b.addOptional(slot: 10, value: UInt32?.none)              // absent
            try b.add(slot: 11, value: 0.0 as Float64, default: 0)        // skipped
            let root = try b.endTable(as: ItemKind.self)
            try b.finish(root: root)
        }
        let bytes = try #require(run.bytes)
        let read = withRoot(bytes) { t throws in
            let present = try (0 ..< 12).map { try t.has(slot: $0) }
            let bits = [
                UInt64(try t.float32(slot: 1).bitPattern),
                try t.float64(slot: 2).bitPattern,
                UInt64(try t.float32(slot: 3, default: quiet).bitPattern),
                UInt64(try t.float32(slot: 4).bitPattern),
            ]
            let values = [
                try t.uint32(slot: 0, default: 5) == 5,
                try t.bool(slot: 5, default: true),
                try t.bool(slot: 6, default: true) == false,
                try t.int8(slot: 7, default: -1) == -1,
                try t.optionalUInt16(slot: 8) == 0,
                try t.optionalUInt32(slot: 9) == 0,
                try t.optionalUInt32(slot: 10) == nil,
            ]
            return (present, bits, values)
        }
        let (present, bits, values) = try read.get()
        #expect(present == [false, true, true, false, true, false, true, false, true, true, false, false])
        #expect(bits == [0x8000_0000, 0x8000_0000_0000_0000, 0x7FC0_0000, 0x7FC0_0001])
        #expect(values.allSatisfy { $0 })
    }

    /// Scalar writes of fields_values in slot order, as indices into `write`.
    static let scalarSlots = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]

    static func write(_ slot: Int, _ b: inout FlatBufferBuilder<15>) throws(FlatBufferError) {
        typealias S = FieldsSlot
        switch slot {
        case S.b: try b.add(slot: slot, value: true, default: false)
        case S.i8: try b.add(slot: slot, value: Int8.min, default: 0)
        case S.u8: try b.add(slot: slot, value: UInt8.max, default: 0)
        case S.i16: try b.add(slot: slot, value: Int16.min, default: 0)
        case S.u16: try b.add(slot: slot, value: UInt16(42), default: 0)
        case S.i32: try b.add(slot: slot, value: Int32.min, default: 0)
        case S.u32: try b.add(slot: slot, value: UInt32.max, default: 0)
        case S.i64: try b.add(slot: slot, value: Int64.min, default: 0)
        case S.u64: try b.add(slot: slot, value: UInt64.max, default: 0)
        case S.f32: try b.add(slot: slot, value: Float32(24.5), default: 0)
        case S.f64: try b.add(slot: slot, value: Float64(-1.25), default: 0)
        case S.seven: try b.add(slot: slot, value: Int32(-7), default: 7)
        default: try b.addOptional(slot: slot, value: UInt16(0))
        }
    }

    static func permutations() -> [[Int]] {
        var orders = [scalarSlots, scalarSlots.reversed(), [12, 0, 7, 3, 9, 1, 11, 5, 2, 8, 4, 10, 6]]
        var seed: UInt64 = 0x2545_F491_4F6C_DD1D
        for _ in 0 ..< 20 {
            var order = scalarSlots
            for i in stride(from: order.count - 1, to: 0, by: -1) {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                order.swapAt(i, Int(seed >> 33) % (i + 1))
            }
            orders.append(order)
        }
        return orders
    }

    @Test("Any field order reads back the same values", arguments: permutations())
    func fieldOrder(order: [Int]) throws {
        func message(_ order: [Int]) -> [UInt8]? {
            build(Slots<15>(), capacity: 256) { b throws(FlatBufferError) in
                try b.startTable(fieldCount: 15)
                for slot in order { try Self.write(slot, &b) }
                let root = try b.endTable(as: FieldsKind.self)
                try b.finish(root: root, identifier: fieldsID)
            }.bytes
        }
        let reference = try #require(message(Self.scalarSlots))
        let permuted = try #require(message(order))
        let a = try withRoot(reference, identifier: fieldsID) { t throws in try fieldsSnapshot(t) }.get()
        let b = try withRoot(permuted, identifier: fieldsID) { t throws in try fieldsSnapshot(t) }.get()
        #expect(a == b)
        #expect(permuted.count % 8 == 0)
    }

    @Test("All fields skipped: the vtable is empty")
    func allSkipped() throws {
        let run = build(Slots<15>(), capacity: 64) { b throws(FlatBufferError) in
            try b.startTable(fieldCount: 15)
            try b.add(slot: FieldsSlot.seven, value: Int32(7), default: 7)
            try b.add(slot: FieldsSlot.u64, value: UInt64(0), default: 0)
            try b.addOptional(slot: FieldsSlot.maybe, value: UInt16?.none)
            let root = try b.endTable(as: FieldsKind.self)
            try b.finish(root: root, identifier: fieldsID)
        }
        #expect(run.bytes == Fixtures.fieldsEmpty)
    }
}

@Suite("Table layout: official fixtures rebuilt")
struct TableFixtureRebuildTests {
    @Test("fields_values: same values as flatc, −0.0 kept")
    func fieldsValues() throws {
        let run = build(Slots<15>(), capacity: 256) { b throws(FlatBufferError) in
            try buildFieldsValues(&b)
        }
        let ours = try #require(run.bytes)
        let mine = try withRoot(ours, identifier: fieldsID) { t throws in try fieldsSnapshot(t) }.get()
        let theirs = try withRoot(Fixtures.fieldsValues, identifier: fieldsID) { t throws in
            try fieldsSnapshot(t)
        }.get()
        // flatc drops −0.0 against the default 0; the builder keeps its bits.
        let f64 = FieldsSlot.f64
        #expect(mine.contains("has\(f64)=true") && theirs.contains("has\(f64)=false"))
        #expect(mine.contains("f64=\(0x8000_0000_0000_0000 as UInt64)"))
        let differs: (String) -> Bool = { $0.hasPrefix("has\(f64)=") || $0.hasPrefix("f64=") }
        #expect(mine.filter { !differs($0) } == theirs.filter { !differs($0) })
    }

    @Test("Same message at exact capacity, short by one, and with surplus")
    func capacities() throws {
        let reference = try #require(build(Slots<15>(), capacity: 512) { b throws(FlatBufferError) in
            try buildFieldsValues(&b)
        }.bytes)
        let exact = reference.count
        for fill: UInt8 in [0x00, 0xFF, 0xA5] {
            for capacity in [exact, exact + 1, exact + 7, exact + 64] {
                let run = build(Slots<15>(), capacity: capacity, fill: fill) { b throws(FlatBufferError) in
                    try buildFieldsValues(&b)
                }
                #expect(run.bytes == reference, "capacity \(capacity) fill \(fill)")
                // Free space on the left keeps the old fill, guards intact.
                let free = 8 + capacity - exact
                #expect(run.storage[0 ..< free].allSatisfy { $0 == fill })
                #expect(run.storage[(8 + capacity)...].allSatisfy { $0 == fill })
            }
            let short = build(Slots<15>(), capacity: exact - 1, fill: fill) { b throws(FlatBufferError) in
                try buildFieldsValues(&b)
            }
            #expect(short.error == .bufferTooSmall)
            #expect(short.state == .failed && short.bytes == nil)
        }
    }

    @Test("Evolution: Swift-built V1 and V2 match flatc and cross-read")
    func evolution() throws {
        let v1 = try #require(build(Slots<5>(), capacity: 128) { b throws(FlatBufferError) in
            try buildItemV1(&b)
        }.bytes)
        let v2 = try #require(build(Slots<5>(), capacity: 128) { b throws(FlatBufferError) in
            try buildItemV2(&b)
        }.bytes)
        #expect(v1 == Fixtures.itemV1)
        #expect(v2 == Fixtures.itemV2)

        // V1 reader of the V2 message: old fields only.
        let old = withRoot(v2, identifier: itemID) { t throws in
            [UInt32(try t.uint16(slot: 0)), try t.uint32(slot: 1)]
        }
        #expect(try old.get() == [3, 4])
        // V2 reader of the V1 message: new fields at their defaults.
        let new = withRoot(v1, identifier: itemID) { t throws in
            [Int64(try t.uint16(slot: 0)), Int64(try t.uint32(slot: 1)),
             Int64(try t.int32(slot: 2, default: 7)),
             try t.optionalUInt16(slot: 3) == nil ? -1 : 0,
             try t.table(slot: 4) == nil ? -1 : 0]
        }
        #expect(try new.get() == [1, 2, 7, -1, -1])
    }
}
