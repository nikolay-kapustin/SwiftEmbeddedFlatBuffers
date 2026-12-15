import Testing
@testable import FlatBuffersCore
import TelemetryBindings

// Operations of several blocks are all or nothing (§4.1): the whole size,
// alignment included, is measured before the first write. And `hasField`,
// the query bindings use for `required` fields (decision Q19).

/// What one operation did to the builder at a given capacity.
struct Attempt {
    var error: FlatBufferError?
    var usedBefore = 0, usedAfter = 0
    /// Storage, slots and the highest written slot are as before.
    var unchanged = false
    var stateAfter = BuilderState.idle
    /// Used again after `reset()`: a new table opens on an empty writer.
    var recovered = false
}

struct BuilderSnapshot: Equatable {
    var bytes: [UInt8], slots: [UInt32], usedSlots: Int, maxAlign: Int

    init<let N: Int>(_ b: borrowing FlatBufferBuilder<N>) {
        let span = b.writer.storage.span
        bytes = span.indices.map { span[$0] }
        slots = (0 ..< N).map { b.table.slots[$0] }
        usedSlots = b.table.usedSlots
        maxAlign = b.writer.maxAlign
    }
}

/// Runs `setup`, then `operation`, in `capacity` bytes. `nil` when already
/// the setup does not fit.
func attempt<T>(
    capacity: Int,
    setup: (inout FlatBufferBuilder<8>) throws(FlatBufferError) -> T,
    operation: (inout FlatBufferBuilder<8>, T) throws(FlatBufferError) -> Void
) -> Attempt? {
    var result: Attempt?
    _ = build(Slots<8>(), capacity: capacity) { b throws(FlatBufferError) in
        let prepared = try setup(&b)
        var a = Attempt()
        let before = BuilderSnapshot(b)
        a.usedBefore = b.writer.used
        do throws(FlatBufferError) { try operation(&b, prepared) } catch { a.error = error }
        a.usedAfter = b.writer.used
        a.unchanged = BuilderSnapshot(b) == before
        a.stateAfter = b.state
        b.reset()
        try b.startTable(fieldCount: 1)
        a.recovered = b.writer.used == 0
        result = a
    }
    return result
}

/// The operation needs exactly `expected` bytes in total: it passes there,
/// and with every smaller capacity the setup fits in, it changes nothing.
func expectAllOrNothing<T>(
    _ name: String, expected: Int,
    setup: (inout FlatBufferBuilder<8>) throws(FlatBufferError) -> T,
    operation: (inout FlatBufferBuilder<8>, T) throws(FlatBufferError) -> Void
) throws {
    // Locals: `#require` would capture the closures as escaping values.
    let whole = attempt(capacity: expected, setup: setup, operation: operation)
    let exact = try #require(whole, "\(name)")
    #expect(exact.error == nil && exact.usedAfter == expected, "\(name)")
    var tested = 0
    for capacity in exact.usedBefore ..< expected {
        let short = attempt(capacity: capacity, setup: setup, operation: operation)
        let a = try #require(short, "\(name) at \(capacity)")
        #expect(a.error == .bufferTooSmall, "\(name) at \(capacity)")
        #expect(a.unchanged && a.usedAfter == a.usedBefore, "\(name) at \(capacity)")
        #expect(a.stateAfter == .failed && a.recovered, "\(name) at \(capacity)")
        tested += 1
    }
    #expect(tested > 0, "\(name)")
}

@Suite("Unions: capacity is checked before the first write")
struct UnionCapacityTests {
    /// An empty table: 8 bytes (soffset and vtable).
    static func emptyTable(_ b: inout FlatBufferBuilder<8>) throws(FlatBufferError) -> Offset<PointK> {
        try b.startTable(fieldCount: 0)
        return try b.endTable(as: PointK.self)
    }

    @Test("createUnionVector: exact size, every smaller capacity writes nothing", arguments: 0 ... 9)
    func create(count: Int) throws {
        // Values 4 + 4n, then tags 4 + n rounded up to 4; a child first when needed.
        let child = count == 0 ? 0 : 8
        let expected = child + 4 + 4 * count + 4 + (count + 3) / 4 * 4
        try expectAllOrNothing("count \(count)", expected: expected, setup: { b throws(FlatBufferError) in
            var members: [UnionOffset<ShapeU>] = []
            if count > 0 {
                let member = try UnionOffset<ShapeU>(tag: 1, target: try Self.emptyTable(&b))
                members = Array(repeating: member, count: count)
            }
            return members
        }, operation: { b, members throws(FlatBufferError) in
            _ = try b.createUnionVector(members.span)
        })
    }

    @Test("addUnion: word and tag together, with every padding", arguments: 0 ... 4)
    func add(scalars: Int) throws {
        // Child 8, `scalars` bytes, padding to 4, word 4, tag 1.
        let expected = 8 + (scalars + 3) / 4 * 4 + 4 + 1
        try expectAllOrNothing("after \(scalars) bytes", expected: expected, setup: { b throws(FlatBufferError) in
            let member = try UnionOffset<ShapeU>(tag: 1, target: try Self.emptyTable(&b))
            try b.startTable(fieldCount: 6)
            for slot in 0 ..< scalars { try b.add(slot: slot, value: UInt8(7)) }
            return member
        }, operation: { b, member throws(FlatBufferError) in
            try b.addUnion(typeSlot: 4, valueSlot: 5, value: member)
        })
    }

    @Test("addUnionVector: both words together, with every padding", arguments: 0 ... 4)
    func addVector(scalars: Int) throws {
        // Two empty vectors 8, `scalars` bytes, padding to 4, two words 8.
        let expected = 8 + (scalars + 3) / 4 * 4 + 8
        try expectAllOrNothing("after \(scalars) bytes", expected: expected, setup: { b throws(FlatBufferError) in
            let vector = try b.createUnionVector([UnionOffset<ShapeU>]().span)
            try b.startTable(fieldCount: 6)
            for slot in 0 ..< scalars { try b.add(slot: slot, value: UInt8(7)) }
            return vector
        }, operation: { b, vector throws(FlatBufferError) in
            try b.addUnionVector(typeSlot: 4, valueSlot: 5, vector: vector)
        })
    }

    @Test("NONE needs no space; a bad target wins over missing space")
    func order() throws {
        let noneRun = attempt(capacity: 8, setup: { b throws(FlatBufferError) in
            _ = try Self.emptyTable(&b)
            try b.startTable(fieldCount: 6)
        }, operation: { b, _ throws(FlatBufferError) in
            try b.addUnion(typeSlot: 4, valueSlot: 5, value: Optional<UnionOffset<ShapeU>>.none)
        })
        let none = try #require(noneRun)
        #expect(none.error == nil && none.unchanged)
        let badRun = attempt(capacity: 8, setup: { b throws(FlatBufferError) in
            _ = try Self.emptyTable(&b)
        }, operation: { b, _ throws(FlatBufferError) in
            let late = try UnionOffset<ShapeU>(tag: 1, target: Offset<PointK>(distance: 64))
            _ = try b.createUnionVector([late].span)
        })
        let bad = try #require(badRun)
        #expect(bad.error == .invalidOffset && bad.unchanged)
    }
}

@Suite("hasField (Q19)")
struct HasFieldTests {
    @Test("Absent, suppressed default and explicit zero are told apart; the state is kept")
    func presence() throws {
        let run = build(Slots<8>(), capacity: 64) { b throws(FlatBufferError) in
            try b.startTable(fieldCount: 4)
            try b.add(slot: 1, value: UInt16(5), default: 5)   // suppressed default
            try b.add(slot: 2, value: UInt16(0))               // explicit zero
            let before = BuilderSnapshot(b)
            let got = [try b.hasField(0), try b.hasField(1), try b.hasField(2), try b.hasField(3)]
            #expect(got == [false, false, true, false])
            #expect(BuilderSnapshot(b) == before && b.state == .table)
        }
        #expect(run.error == nil)
    }

    @Test("Outside the declared slots: invalidSlot, the table stays open", arguments: [-1, 4, 7, 8, .max, .min])
    func slotRange(slot: Int) {
        let run = build(Slots<8>(), capacity: 64) { b throws(FlatBufferError) in
            try b.startTable(fieldCount: 4)
            _ = try b.hasField(slot)
        }
        #expect(run.error == .invalidSlot && run.state == .table)
    }

    @Test("Without an open table: invalidState, the state is kept")
    func states() {
        let cases: [(BuilderState, (inout FlatBufferBuilder<8>) throws(FlatBufferError) -> Void)] = [
            (.idle, { _ throws(FlatBufferError) in }),
            (.finished, { b throws(FlatBufferError) in try buildSample(&b) }),
            (.failed, { b throws(FlatBufferError) in b.abandon() }),
        ]
        for (state, setup) in cases {
            let run = build(Slots<8>(), capacity: 64) { b throws(FlatBufferError) in
                try setup(&b)
                _ = try b.hasField(0)
            }
            #expect(run.error == .invalidState && run.state == state, "\(state)")
        }
    }

    @Test("Binding end: its own error only for a missing field, otherwise the original one")
    func bindingEnd() {
        // No open table: not a missing field.
        let closed = build(Slots<32>(), capacity: 256) { b throws(FlatBufferError) in
            _ = try Frame.end(&b)
        }
        #expect(closed.error == .invalidState && closed.state == .failed)
        // Another, smaller table is open: the slot does not exist in it.
        let other = build(Slots<32>(), capacity: 256) { b throws(FlatBufferError) in
            try b.startTable(fieldCount: 2)
            _ = try Frame.end(&b)
        }
        #expect(other.error == .invalidSlot && other.state == .failed)
        let missing = build(Slots<32>(), capacity: 256) { b throws(FlatBufferError) in
            try Frame.start(&b)
            _ = try Frame.end(&b)
        }
        #expect(missing.error == .missingRequiredField && missing.state == .failed)
        // The field is there but the table does not fit: endTable's error.
        let full = build(Slots<32>(), capacity: 40) { b throws(FlatBufferError) in
            let name = try b.createString(utf8("gw").span)
            let device = try Device.create(builder: &b, name: name)
            try Frame.start(&b)
            try Frame.addDevice(&b, device)
            _ = try Frame.end(&b)
        }
        #expect(full.error == .bufferTooSmall && full.state == .failed)
    }
}
