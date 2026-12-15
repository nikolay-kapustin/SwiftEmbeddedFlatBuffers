import Testing
@testable import FlatBuffersCore

// Object graphs under the verifier: nested tables, arrays of children,
// repeated references (a DAG whose visits grow exponentially), shared
// vtables and a cyclic schema. References only point forward, so the
// data itself has no cycles; the budgets bound every traversal.
//
// Test schema (cyclic): table Node { value:uint; children:[Node]; next:Node; }

enum NodeK {}

enum NodeSchema: VerificationSchema {
    static func field(of type: Int, at index: Int) -> FieldRule? {
        guard type == 0 else { return nil }
        switch index {
        case 0: return .scalar(slot: 0, width: 4)
        case 1: return .tableVector(slot: 1, type: 0)
        case 2: return .table(slot: 2, type: 0)
        default: return nil
        }
    }

    static func unionMember(of union: Int, tag: UInt8) -> Int? { nil }
}

func node<let N: Int>(
    _ b: inout FlatBufferBuilder<N>, value: UInt32, children: Offset<VectorRef<TableRef<NodeK>>>? = nil,
    next: Offset<NodeK>? = nil
) throws(FlatBufferError) -> Offset<NodeK> {
    try b.startTable(fieldCount: 3)
    try b.add(slot: 0, value: value, default: 0)
    if let children { try b.addOffset(slot: 1, target: children) }
    if let next { try b.addOffset(slot: 2, target: next) }
    return try b.endTable(as: NodeK.self)
}

/// A chain of `length` nodes linked through `next`.
func chain(_ length: Int) -> [UInt8] {
    let run = build(Slots<4>(), capacity: 64 * length + 64) { b throws(FlatBufferError) in
        var last: Offset<NodeK>? = nil
        for i in 0 ..< length { last = try node(&b, value: UInt32(i), next: last) }
        try b.finish(root: last!)
    }
    return run.bytes ?? []
}

/// `levels` levels where each node lists the node below `fanout` times:
/// fanout^levels visits from a message of linear size.
func dag(levels: Int, fanout: Int) -> [UInt8] {
    let run = build(Slots<4>(), capacity: 4096) { b throws(FlatBufferError) in
        var below = try node(&b, value: 0)
        for level in 1 ... levels {
            let children = try b.createTableVector(Array(repeating: below, count: fanout).span)
            below = try node(&b, value: UInt32(level), children: children)
        }
        try b.finish(root: below)
    }
    return run.bytes ?? []
}

@Suite("Verifier: graphs")
struct GraphTests {
    @Test("Nested chain: depth equals length; one less is verificationLimit")
    func nestedChain() throws {
        let bytes = chain(6)
        let s = try verify(NodeSchema.self, bytes).get()
        #expect(s.depth == 6 && s.objects == 6)
        let tight = VerificationLimits(maxDepth: 5, maxObjects: 100, maxBytes: 10_000)
        #expect(failure(verify(NodeSchema.self, bytes, limits: tight)) == .verificationLimit)
        // A long chain cannot exhaust the native stack: the stack is D frames.
        let long = chain(200)
        #expect(failure(verify(NodeSchema.self, long)) == .verificationLimit)
        let deep = VerificationLimits(maxDepth: 300, maxObjects: 1000, maxBytes: 100_000)
        // D = 8 still bounds it, whatever maxDepth says.
        #expect(failure(verify(NodeSchema.self, long, limits: deep)) == .verificationLimit)
    }

    @Test("Array of children: each element is a frame-free visit at the same depth")
    func children() throws {
        let run = build(Slots<4>(), capacity: 1024) { b throws(FlatBufferError) in
            var kids: [Offset<NodeK>] = []
            for i in 0 ..< 10 { kids.append(try node(&b, value: UInt32(i))) }
            let v = try b.createTableVector(kids.span)
            try b.finish(root: try node(&b, value: 99, children: v))
        }
        let s = try verify(NodeSchema.self, try #require(run.bytes)).get()
        // Root table, vector frame, one child at a time.
        #expect(s.objects == 12 && s.depth == 3)
    }

    @Test("Repeated references are counted on every visit")
    func repeated() throws {
        let bytes = dag(levels: 3, fanout: 4)
        let s = try verify(NodeSchema.self, bytes).get()
        // Tables: 1 + 4 + 16 + 64 = 85; vectors: 1 + 4 + 16 = 21.
        #expect(s.objects == 106)
        #expect(bytes.count < 400)
    }

    @Test("Exponential DAG: a small message stops at the object budget")
    func explosion() throws {
        // 16^6 ≈ 16.7 million visits in a message of a few hundred bytes.
        let bytes = dag(levels: 6, fanout: 16)
        #expect(bytes.count < 1024)
        let limits = VerificationLimits(maxDepth: 16, maxObjects: 5000, maxBytes: 1 << 30)
        #expect(failure(verify(NodeSchema.self, bytes, limits: limits)) == .verificationLimit)
        // The byte budget alone also stops it.
        let bytesOnly = VerificationLimits(maxDepth: 16, maxObjects: .max, maxBytes: 50_000)
        #expect(failure(verify(NodeSchema.self, bytes, limits: bytesOnly)) == .verificationLimit)
    }

    @Test("An error in the last child of the last level is found")
    func lastChild() throws {
        let run = build(Slots<4>(), capacity: 1024) { b throws(FlatBufferError) in
            var kids: [Offset<NodeK>] = []
            for i in 0 ..< 5 { kids.append(try node(&b, value: UInt32(0xABC0 + i))) }
            let v = try b.createTableVector(kids.span)
            try b.finish(root: try node(&b, value: 1, children: v))
        }
        var bytes = try #require(run.bytes)
        #expect(failure(verify(NodeSchema.self, bytes)) == nil)
        // The last child's soffset is the word right before its value 0xABC4.
        let value = try onlyIndex(of: [0xC4, 0xAB, 0, 0], in: bytes)
        put(0x7FFF_FFF0, at: value - 4, in: &bytes)
        #expect(failure(verify(NodeSchema.self, bytes)) != nil)
        // Reading only the root does not notice it.
        #expect(failure(withRoot(bytes) { t throws in _ = try t.uint32(slot: 0) }) == nil)
    }

    @Test("Different tables sharing one vtable (flatc output)")
    func sharedVTable() throws {
        // flatc deduplicates the vtables of the three Readings.
        let positions = withRoot(Fixtures.telemetry, identifier: FileIdentifier(0x54, 0x4C, 0x4D, 0x59)) { t throws in
            guard let readings = try t.tableVector(of: NodeK.self, slot: 20) else { throw FlatBufferError.missingRequiredField }
            var tables: [Int] = [], vtables: [Int] = []
            for i in 0 ..< readings.count {
                let r = try readings.table(at: i)
                tables.append(r.position)
                vtables.append(r.vtablePosition)
            }
            return (tables, vtables)
        }
        let (tables, vtables) = try positions.get()
        #expect(Set(tables).count == 3)
        #expect(Set(vtables).count < 3)
        #expect(failure(verifyTelemetry(Fixtures.telemetry)) == nil)
    }

    @Test("Two tables open at once are refused by the builder")
    func twoOpen() {
        let run = build(Slots<4>(), capacity: 256) { b throws(FlatBufferError) in
            try b.startTable(fieldCount: 3)
            try b.startTable(fieldCount: 3)
        }
        #expect(run.error == .invalidState && run.state == .failed)
    }
}
