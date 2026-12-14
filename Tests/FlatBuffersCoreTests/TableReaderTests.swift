import Testing
@testable import FlatBuffersCore

// Slots, presence, defaults, optionals and child tables (§3.3, steps 5–6).

@Suite("Table: official fixtures")
struct TableFixtureTests {
    @Test("Every scalar width from Fields.fbs as written by flatc")
    func allWidths() throws {
        typealias S = FieldsSlot
        let result = withRoot(Fixtures.fieldsValues, identifier: fieldsID) { t throws in
            #expect(try t.bool(slot: S.b) == true)
            #expect(try t.int8(slot: S.i8) == .min)
            #expect(try t.uint8(slot: S.u8) == .max)
            #expect(try t.int16(slot: S.i16) == .min)
            #expect(try t.uint16(slot: S.u16) == 42)
            #expect(try t.int32(slot: S.i32) == .min)
            #expect(try t.uint32(slot: S.u32) == .max)
            #expect(try t.int64(slot: S.i64) == .min)
            #expect(try t.uint64(slot: S.u64) == .max)
            #expect(try t.float32(slot: S.f32).bitPattern == 0x41C4_0000)
            // flatc compares −0.0 == 0.0 and omits the field as a default.
            #expect(try t.has(slot: S.f64) == false)
            #expect(try t.float64(slot: S.f64, default: 1.5) == 1.5)
            // Absent field with a non-zero schema default.
            #expect(try t.has(slot: S.seven) == false)
            #expect(try t.int32(slot: S.seven, default: 7) == 7)
            // Optional scalar written as an explicit zero stays a value.
            #expect(try t.optionalUInt16(slot: S.maybe) == 0)
            #expect(try t.has(slot: S.maybe))
            // The generic and concrete accessors agree.
            #expect(try t.scalar(UInt64.self, slot: S.u64, default: 0) == .max)
            #expect(try t.optionalScalar(Int8.self, slot: S.i8) == .min)
            return t.slotCount
        }
        #expect(try result.get() == 15)
    }

    @Test("Empty table: every field absent, defaults and nils")
    func emptyTable() throws {
        typealias S = FieldsSlot
        let result = withRoot(Fixtures.fieldsEmpty, identifier: fieldsID) { t throws in
            #expect(t.vtableLength == 4 && t.objectLength == 4 && t.slotCount == 0)
            for slot in 0 ... S.other { #expect(try t.has(slot: slot) == false) }
            #expect(try t.int32(slot: S.seven, default: 7) == 7)
            #expect(try t.optionalUInt16(slot: S.maybe) == nil)
            #expect(try t.bool(slot: S.b) == false)
            #expect(try t.float64(slot: S.f64, default: -2.5) == -2.5)
            #expect(try t.table(slot: S.child) == nil)
            do throws(FlatBufferError) {
                _ = try t.requiredTable(slot: S.child)
                Issue.record("required child must be missing")
            } catch {
                #expect(error == .missingRequiredField)
            }
            return 0
        }
        #expect(try result.get() == 0)
    }

    @Test("Child tables, including one whose vtable is shared and lies to the right")
    func sharedVTable() throws {
        typealias S = FieldsSlot
        let result = withRoot(Fixtures.fieldsValues, identifier: fieldsID) { t throws in
            let child = try t.requiredTable(slot: S.child)
            guard let other = try t.table(slot: S.other) else { throw FlatBufferError.invalidState }
            return (child.position, child.vtablePosition, try child.int32(slot: S.i32),
                    other.position, other.vtablePosition, try other.int32(slot: S.i32))
        }
        let (childT, childV, childValue, otherT, otherV, otherValue) = try result.get()
        #expect(childValue == 42 && otherValue == 42)
        // One vtable for both tables, after `other` in memory.
        #expect(childV == otherV)
        #expect(otherV > otherT)
        // The soffset of `other` is negative at the byte level.
        let s = Image(Fixtures.fieldsValues).i32(at: otherT)
        #expect(s < 0 && otherT - Int(s) == otherV)
        #expect(childT - Int(Image(Fixtures.fieldsValues).i32(at: childT)) == childV)
    }

    @Test("Old reader on a new buffer and new reader on an old buffer")
    func evolution() throws {
        // V1 slots: a = 0, b = 1. V2 adds c = 2 (default 7), d = 3 (optional), e = 4.
        let oldReadsNew = withRoot(Fixtures.itemV2, identifier: itemID) { t throws in
            (try t.uint16(slot: 0), try t.uint32(slot: 1))
        }
        #expect(try oldReadsNew.get() == (3, 4))

        let newReadsOld = withRoot(Fixtures.itemV1, identifier: itemID) { t throws in
            #expect(t.slotCount == 2)
            #expect(try t.has(slot: 2) == false && t.has(slot: 4) == false)
            #expect(try t.table(slot: 4) == nil)
            return (try t.uint16(slot: 0), try t.uint32(slot: 1),
                    try t.int32(slot: 2, default: 7), try t.optionalUInt16(slot: 3))
        }
        let (a, b, c, d) = try newReadsOld.get()
        #expect(a == 1 && b == 2 && c == 7 && d == nil)

        let newReadsNew = withRoot(Fixtures.itemV2, identifier: itemID) { t throws in
            let e = try t.requiredTable(slot: 4)
            return (try t.int32(slot: 2, default: 7), try t.optionalUInt16(slot: 3),
                    try e.uint16(slot: 0), try e.has(slot: 4))
        }
        let (c2, d2, ea, eHasE) = try newReadsNew.get()
        #expect(c2 == -5 && d2 == 0 && ea == 6 && eHasE == false)
    }

    @Test("Wrong file identifier on each fixture")
    func wrongIdentifiers() {
        #expect(failure(withRoot(Fixtures.fieldsValues, identifier: testID) { _ in 0 })
            == .invalidFileIdentifier)
        #expect(failure(withRoot(Fixtures.itemV1, identifier: fieldsID) { _ in 0 })
            == .invalidFileIdentifier)
    }
}

@Suite("Table: slots and presence")
struct TableSlotTests {
    /// slot 0 absent (0), slot 1 explicit zero, slot 2 = 9; short vtable of 3 slots.
    var presence: HandTable {
        HandTable(slots: [0, 4, 8], objectBytes: 12,
                  fields: [(4, le(0, width: 4)), (8, le(9, width: 4))])
    }

    @Test("Zero entry, short vtable, explicit zero and non-zero default")
    func presenceRules() throws {
        let result = withRoot(presence.bytes) { t throws in
            #expect(try t.has(slot: 0) == false)        // zero entry
            #expect(try t.uint32(slot: 0, default: 7) == 7)
            #expect(try t.optionalUInt32(slot: 0) == nil)
            #expect(try t.has(slot: 1))                  // written zero
            #expect(try t.uint32(slot: 1, default: 7) == 0)
            #expect(try t.optionalUInt32(slot: 1) == 0)
            #expect(try t.uint32(slot: 2, default: 7) == 9)
            #expect(try t.has(slot: 3) == false)         // beyond the vtable
            #expect(try t.uint32(slot: 3, default: 7) == 7)
            #expect(try t.optionalUInt32(slot: 3) == nil)
            #expect(try t.has(slot: FlatBufferLimits.maxVTableSlots - 1) == false)
            return t.slotCount
        }
        #expect(try result.get() == 3)
    }

    @Test("Slots outside the format are invalidSlot",
          arguments: [-1, Int.min, FlatBufferLimits.maxVTableSlots, Int.max])
    func invalidSlots(slot: Int) {
        let result = withRoot(presence.bytes) { t throws in try t.has(slot: slot) }
        #expect(failure(result) == .invalidSlot)
        let read = withRoot(presence.bytes) { t throws in try t.optionalUInt8(slot: slot) }
        #expect(failure(read) == .invalidSlot)
    }

    @Test("Bool reads any non-zero byte as true")
    func boolNonZero() throws {
        let table = HandTable(slots: [4], objectBytes: 5, fields: [(4, [0x02])])
        #expect(withRoot(table.bytes) { t throws in try t.bool(slot: 0) } == .success(true))
    }

    /// One field at offset `f` of `width` bytes in an object of `objectBytes`.
    func read(width: Int, f: UInt16, objectBytes: Int) -> Result<UInt64, FlatBufferError> {
        let table = HandTable(slots: [f], objectBytes: objectBytes)
        return withRoot(table.bytes) { t throws in
            switch width {
            case 1: UInt64(try t.uint8(slot: 0))
            case 2: UInt64(try t.uint16(slot: 0))
            case 4: UInt64(try t.uint32(slot: 0))
            default: try t.uint64(slot: 0)
            }
        }
    }

    @Test("Field offsets: inside the object, width fits, aligned", arguments: [1, 2, 4, 8])
    func fieldBounds(width: Int) {
        let object = 24
        for f in 0 ... object + 2 {
            let result = read(width: width, f: UInt16(f), objectBytes: object)
            let expected: FlatBufferError?
            if f == 0 { expected = nil }                                    // absent
            else if f < 4 || f >= object { expected = .invalidVTable }
            else if f + width > object { expected = .invalidVTable }
            else if f % width != 0 { expected = .invalidAlignment }
            else { expected = nil }
            #expect(failure(result) == expected, "width \(width), f \(f)")
        }
    }

    @Test("Field in the last bytes of the message: width 2 at L − 2")
    func lastBytes() throws {
        // objectBytes 8, field at f = 6 → bytes T + 6 ..< T + 8 = L.
        let table = HandTable(slots: [6], objectBytes: 8, fields: [(6, [0x34, 0x12])])
        #expect(table.bytes.count == table.table + 8)
        #expect(withRoot(table.bytes) { t throws in try t.uint16(slot: 0) } == .success(0x1234))
        // The same field widened to 4 bytes no longer fits the object.
        #expect(withRoot(table.bytes) { t throws in try t.uint32(slot: 0) }
            == .failure(.invalidVTable))
    }

    @Test("has() rejects an entry outside the object, regardless of type")
    func hasValidatesEntry() {
        for f: UInt16 in [1, 2, 3, 12, 13, .max] {
            let table = HandTable(slots: [f], objectBytes: 12)
            #expect(failure(withRoot(table.bytes) { t throws in try t.has(slot: 0) })
                == .invalidVTable, "f \(f)")
        }
    }
}

@Suite("Table: references")
struct TableReferenceTests {
    /// Root with one reference field at f = 4 holding `u`, followed by a
    /// valid child table (vtable [6, 8, 4], u16 = 42) when `child` is true.
    func message(u: UInt32? = nil) -> [UInt8] {
        // Root: [0: root=8][4: vtable 6,8,4 (6 bytes)][pad 2]... laid out by hand:
        //  0  root = 12
        //  4  root vtable: 6, 8, 4
        // 10  pad
        // 12  root table: s = 8, ref word at 16
        // 20  child vtable: 6, 8, 6
        // 26  pad
        // 28  child table: s = 8, pad, u16 at 34 = 42
        var image = Image(count: 36)
        image.put(UInt32(12), at: 0)
        image.put(UInt16(6), at: 4); image.put(UInt16(8), at: 6); image.put(UInt16(4), at: 8)
        image.put(Int32(8), at: 12)
        image.put(u ?? 12, at: 16)                       // 16 + 12 = 28
        image.put(UInt16(6), at: 20); image.put(UInt16(8), at: 22); image.put(UInt16(6), at: 24)
        image.put(Int32(8), at: 28)
        image.put(UInt16(42), at: 34)
        return image.bytes
    }

    func child(_ bytes: [UInt8]) -> Result<UInt16, FlatBufferError> {
        withRoot(bytes) { t throws in
            guard let child = try t.table(slot: 0) else { return 0 }
            return try child.uint16(slot: 0)
        }
    }

    @Test("A valid reference is followed from its own word, not from T")
    func valid() { #expect(child(message()) == .success(42)) }

    @Test("Offsets below 4 are invalidOffset", arguments: [UInt32(0), 1, 2, 3])
    func tooSmall(u: UInt32) { #expect(child(message(u: u)) == .failure(.invalidOffset)) }

    @Test("Targets beyond the message are outOfBounds", arguments: [UInt32(21), 24, 0x7FFF_FFFF, .max])
    func beyond(u: UInt32) { #expect(child(message(u: u)) == .failure(.outOfBounds)) }

    @Test("A misaligned target table is invalidAlignment")
    func misalignedTarget() { #expect(child(message(u: 6)) == .failure(.invalidAlignment)) } // 22

    @Test("A reference stored at a misaligned position is invalidAlignment")
    func misalignedWord() {
        var image = Image(message())
        image.put(UInt16(12), at: 6)  // objectBytes 12: f = 6 fits 4 bytes
        image.put(UInt16(6), at: 8)   // f = 6 → word at 18
        #expect(child(image.bytes) == .failure(.invalidAlignment))
    }

    @Test("The target's own vtable is validated, and may not reach the header")
    func targetVTable() {
        var image = Image(message())
        image.put(Int32(28), at: 28)  // child V = 0: inside the root word
        #expect(child(image.bytes) == .failure(.invalidOffset))
        image.put(Int32(0), at: 28)
        #expect(child(image.bytes) == .failure(.invalidVTable))
    }

    @Test("requiredTable distinguishes absence from corruption")
    func required() {
        var image = Image(message())
        image.put(UInt16(0), at: 8)   // slot 0 absent
        let absent = withRoot(image.bytes) { t throws in try t.requiredTable(slot: 0).position }
        #expect(absent == .failure(.missingRequiredField))
        let corrupt = withRoot(message(u: 0)) { t throws in try t.requiredTable(slot: 0).position }
        #expect(corrupt == .failure(.invalidOffset))
        let present = withRoot(message()) { t throws in try t.requiredTable(slot: 0).position }
        #expect(present == .success(28))
    }
}

@Suite("Table: corruption never traps")
struct TableRobustnessTests {
    static let inputs: [(String, [UInt8], FileIdentifier?)] = [
        ("sample", Fixtures.sample, testID),
        ("fieldsValues", Fixtures.fieldsValues, fieldsID),
        ("itemV2", Fixtures.itemV2, itemID),
    ]

    @Test("Every truncation of the official fixtures fails or reads safely")
    func truncations() {
        for (name, bytes, id) in Self.inputs {
            for length in 0 ..< bytes.count {
                let cut = Array(bytes[..<length])
                _ = withRoot(cut, identifier: id) { t in walkAll(t, depth: 3) }
            }
            #expect(failure(withRoot(bytes, identifier: id) { t in walkAll(t, depth: 3) }) == nil, "\(name)")
        }
    }

    @Test("Every value of every byte of the official fixtures")
    func byteMutations() {
        var outcomes = 0
        for (_, bytes, id) in Self.inputs {
            for position in bytes.indices {
                for value in 0 ... 255 where UInt8(value) != bytes[position] {
                    var mutated = bytes
                    mutated[position] = UInt8(value)
                    switch withRoot(mutated, identifier: id, { t in walkAll(t, depth: 3) }) {
                    case .success: outcomes += 1
                    case .failure: outcomes += 1
                    }
                }
            }
        }
        #expect(outcomes == Self.inputs.reduce(0) { $0 + $1.1.count * 255 })
    }
}
