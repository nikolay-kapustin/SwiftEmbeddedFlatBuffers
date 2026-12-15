import Testing
@testable import FlatBuffersCore

// Unions and union vectors: writing, reading, corruption (§3.4, §4.3,
// decisions Q15 and Q15-2). Layout of the test scene, like UnionVector.fbs:
// slots 0/1 shapes ([ubyte] tags, [offset] values), 2/3 single (tag, value),
// 4 id:uint. Shape members: 1 Point { x:int; y:int }, 2 Label { text:string }.

enum ShapeU {}
enum PointK: TableKind {}
enum LabelK: TableKind {}
enum SceneK: TableKind {}

enum Scene {
    static let shapesType = 0, shapes = 1, singleType = 2, single = 3, id = 4
}

func pointShape<let N: Int>(
    _ b: inout FlatBufferBuilder<N>, _ x: Int32, _ y: Int32
) throws(FlatBufferError) -> UnionOffset<ShapeU> {
    try b.startTable(fieldCount: 2)
    try b.add(slot: 0, value: x, default: 0)
    try b.add(slot: 1, value: y, default: 0)
    return try UnionOffset(tag: 1, target: try b.endTable(as: PointK.self))
}

func labelShape<let N: Int>(
    _ b: inout FlatBufferBuilder<N>, _ text: String
) throws(FlatBufferError) -> UnionOffset<ShapeU> {
    let s = try b.createString(utf8(text).span)
    try b.startTable(fieldCount: 1)
    try b.addOffset(slot: 0, target: s)
    return try UnionOffset(tag: 2, target: try b.endTable(as: LabelK.self))
}

/// A scene whose table body is written by `fields` (children first, in `children`).
func sceneMessage(
    children: (inout FlatBufferBuilder<8>) throws(FlatBufferError) -> Void = { _ throws(FlatBufferError) in },
    fields: (inout FlatBufferBuilder<8>) throws(FlatBufferError) -> Void
) -> BuildRun {
    build(Slots<8>(), capacity: 512) { b throws(FlatBufferError) in
        try children(&b)
        try b.startTable(fieldCount: 5)
        try fields(&b)
        try b.add(slot: Scene.id, value: UInt32(7), default: 0)
        try b.finish(root: try b.endTable(as: SceneK.self))
    }
}

/// `[tag, x, y]` of a point or `[tag] + text` of a label.
/// The tag is checked before the target is interpreted, as in generated code.
func shapeValue(_ u: borrowing UnionReader) throws -> [Int64] {
    switch u.tag {
    case 1:
        let t = try u.table()
        return [1, Int64(try t.int32(slot: 0)), Int64(try t.int32(slot: 1))]
    case 2:
        let t = try u.table()
        guard let s = try t.string(slot: 0) else { throw FlatBufferError.missingRequiredField }
        return [2] + array(s).map(Int64.init)
    default: throw FlatBufferError.unknownUnionTag
    }
}

/// Little-endian `UInt32` store into a byte array.
func put(_ value: UInt32, at p: Int, in bytes: inout [UInt8]) {
    for i in 0 ..< 4 { bytes[p + i] = UInt8(truncatingIfNeeded: value >> (8 * UInt32(i))) }
}

@Suite("Unions: writing")
struct UnionWriteTests {
    @Test("Tag 0 is not a member: NONE is the absence of a value")
    func noneTag() throws {
        let run = build(Slots<1>(), capacity: 64) { b throws(FlatBufferError) in
            try b.startTable(fieldCount: 1)
            let t = try b.endTable(as: PointK.self)
            _ = try UnionOffset<ShapeU>(tag: 0, target: t)
        }
        #expect(run.error == .invalidUnion)
        // Making the choice touches no builder state.
        #expect(run.state == .idle)
    }

    @Test("NONE writes neither slot; a member writes tag and reference")
    func single() throws {
        let none = sceneMessage { b throws(FlatBufferError) in
            try b.addUnion(typeSlot: Scene.singleType, valueSlot: Scene.single, value: Optional<UnionOffset<ShapeU>>.none)
        }
        let noneBytes = try #require(none.bytes)
        let absent = withRoot(noneBytes) { t throws in
            #expect(try !t.has(slot: Scene.singleType) && !t.has(slot: Scene.single))
            #expect(isNone(try t.union(typeSlot: Scene.singleType, valueSlot: Scene.single)))
        }
        #expect(failure(absent) == nil)

        var member: UnionOffset<ShapeU>?
        let run = sceneMessage(children: { b throws(FlatBufferError) in member = try labelShape(&b, "one") }) {
            b throws(FlatBufferError) in
            try b.addUnion(typeSlot: Scene.singleType, valueSlot: Scene.single, value: member)
        }
        let bytes = try #require(run.bytes)
        let read = withRoot(bytes) { t throws in
            #expect(try t.uint8(slot: Scene.singleType) == 2)
            let u = try some(try t.union(typeSlot: Scene.singleType, valueSlot: Scene.single))
            #expect(u.tag == 2)
            #expect(try shapeValue(u) == [2] + utf8("one").map(Int64.init))
        }
        #expect(failure(read) == nil)
    }

    @Test("addUnion checks slots, duplicates and target before writing")
    func addUnionChecks() throws {
        // (typeSlot, valueSlot, pre-written slot, target distance) → error.
        let cases: [(Int, Int, Int?, Int?, FlatBufferError)] = [
            (2, 2, nil, nil, .invalidSlot),     // same slot twice
            (5, 3, nil, nil, .invalidSlot),     // outside fieldCount
            (2, -1, nil, nil, .invalidSlot),
            (2, 3, 2, nil, .duplicateSlot),     // tag slot taken
            (2, 3, 3, nil, .duplicateSlot),     // value slot taken
            (2, 3, nil, 2, .invalidOffset),     // misaligned target
            (2, 3, nil, 4096, .invalidOffset),  // beyond the written bytes
        ]
        for (typeSlot, valueSlot, taken, distance, expected) in cases {
            var usedBefore = 0
            let run = build(Slots<8>(), capacity: 512) { b throws(FlatBufferError) in
                var member = try pointShape(&b, 1, 2)
                if let distance { member = try UnionOffset(tag: 1, target: Offset<PointK>(distance: distance)) }
                try b.startTable(fieldCount: 5)
                if let taken { try b.add(slot: taken, value: UInt32(1), default: 0) }
                usedBefore = b.writer.used
                try b.addUnion(typeSlot: typeSlot, valueSlot: valueSlot, value: member)
            }
            #expect(run.error == expected, "\(typeSlot) \(valueSlot) \(String(describing: taken))")
            #expect(run.state == .failed && run.used == usedBefore)
        }
    }

    @Test("NONE still checks its slots")
    func noneChecksSlots() {
        let run = build(Slots<8>(), capacity: 256) { b throws(FlatBufferError) in
            try b.startTable(fieldCount: 5)
            try b.addUnion(typeSlot: 3, valueSlot: 3, value: Optional<UnionOffset<ShapeU>>.none)
        }
        #expect(run.error == .invalidSlot)
    }

    @Test("Union vector layout: values vector, then tags vector")
    func vectorLayout() throws {
        let run = build(Slots<2>(), capacity: 128) { b throws(FlatBufferError) in
            try b.startTable(fieldCount: 0)
            let t = try b.endTable(as: PointK.self)   // 4 (soffset) + 4 (vtable) = 8
            let a = try UnionOffset<ShapeU>(tag: 1, target: t)
            let c = try UnionOffset<ShapeU>(tag: 7, target: t)
            let v = try b.createUnionVector([a, c].span)
            #expect(v.types.position == b.writer.used)
            #expect(v.values.position == 8 + 12)
        }
        #expect(run.error == nil)
        let end = 8 + 128
        // From the end: table (8), values [2][→t][→t] (12), tags [2][1 7 0 0] (8).
        #expect(Array(run.storage[end - 28 ..< end - 8])
            == [2, 0, 0, 0, 1, 7, 0, 0, 2, 0, 0, 0, 12, 0, 0, 0, 8, 0, 0, 0])
    }

    @Test("Empty union vector: two empty vectors")
    func emptyVector() throws {
        let run = sceneMessage(children: { b throws(FlatBufferError) in }) { _ throws(FlatBufferError) in }
        #expect(run.error == nil)
        var offsets: UnionVectorOffset<ShapeU>?
        let empty = sceneMessage(children: { b throws(FlatBufferError) in
            offsets = try b.createUnionVector(Array<UnionOffset<ShapeU>>().span)
        }) { b throws(FlatBufferError) in
            try b.addUnionVector(typeSlot: Scene.shapesType, valueSlot: Scene.shapes, vector: offsets!)
        }
        let bytes = try #require(empty.bytes)
        let read = withRoot(bytes) { t throws in
            let v = try some(try t.unionVector(typeSlot: Scene.shapesType, valueSlot: Scene.shapes))
            let isEmpty = v.isEmpty
            #expect(isEmpty)
            #expect(throws: FlatBufferError.indexOutOfRange) { try v.tag(at: 0) }
        }
        #expect(failure(read) == nil)
    }

    @Test("createUnionVector: idle state, every target checked before writing")
    func vectorChecks() {
        let inTable = build(Slots<2>(), capacity: 128) { b throws(FlatBufferError) in
            let m = try pointShape(&b, 1, 1)
            try b.startTable(fieldCount: 1)
            _ = try b.createUnionVector([m].span)
        }
        #expect(inTable.error == .invalidState && inTable.state == .failed)
        for distance in [2, 4096] {
            var usedBefore = 0
            let run = build(Slots<2>(), capacity: 256) { b throws(FlatBufferError) in
                let good = try pointShape(&b, 1, 1)
                let bad = try UnionOffset<ShapeU>(tag: 1, target: Offset<PointK>(distance: distance))
                usedBefore = b.writer.used
                _ = try b.createUnionVector([good, good, bad].span)
            }
            #expect(run.error == .invalidOffset && run.used == usedBefore, "distance \(distance)")
        }
    }

    @Test("addUnionVector checks both slots and both vectors")
    func addVectorChecks() {
        let cases: [(Int, Int, FlatBufferError)] = [(0, 0, .invalidSlot), (0, 9, .invalidSlot)]
        for (typeSlot, valueSlot, expected) in cases {
            let run = build(Slots<8>(), capacity: 256) { b throws(FlatBufferError) in
                let m = try pointShape(&b, 1, 1)
                let v = try b.createUnionVector([m].span)
                try b.startTable(fieldCount: 5)
                try b.addUnionVector(typeSlot: typeSlot, valueSlot: valueSlot, vector: v)
            }
            #expect(run.error == expected)
        }
        // A vector finished after the table was opened is not a valid target.
        let late = build(Slots<8>(), capacity: 256) { b throws(FlatBufferError) in
            let m = try pointShape(&b, 1, 1)
            let v = try b.createUnionVector([m].span)
            let forged = UnionVectorOffset<ShapeU>(types: Offset(distance: v.types.position + 64),
                                                   values: v.values)
            try b.startTable(fieldCount: 5)
            try b.addUnionVector(typeSlot: 0, valueSlot: 1, vector: forged)
        }
        #expect(late.error == .invalidOffset)
    }
}

@Suite("Unions: reading")
struct UnionReadTests {
    /// A scene with the mixed vector and a single label, Swift-built.
    func mixedScene() throws -> [UInt8] {
        var v: UnionVectorOffset<ShapeU>?
        var single: UnionOffset<ShapeU>?
        let run = sceneMessage(children: { b throws(FlatBufferError) in
            let s0 = try pointShape(&b, 1, -2), s1 = try labelShape(&b, "alpha")
            let s2 = try pointShape(&b, .max, .min)
            v = try b.createUnionVector([s0, s1, s2].span)
            single = try labelShape(&b, "one")
        }) { b throws(FlatBufferError) in
            try b.addUnionVector(typeSlot: Scene.shapesType, valueSlot: Scene.shapes, vector: v!)
            try b.addUnion(typeSlot: Scene.singleType, valueSlot: Scene.single, value: single)
        }
        return try #require(run.bytes)
    }

    @Test("Official fixtures: mixed, empty and absent union vectors")
    func fixtures() throws {
        let uvec = FileIdentifier(0x55, 0x56, 0x45, 0x43)
        let mixed = withRoot(Fixtures.unionVectorMixed, identifier: uvec) { t throws in
            let v = try some(try t.unionVector(typeSlot: 0, valueSlot: 1))
            #expect(v.count == 4)
            var got: [[Int64]] = []
            for i in 0 ..< v.count { got.append(try shapeValue(try some(try v.element(at: i)))) }
            #expect(got == [[1, 1, -2], [2] + utf8("alpha").map(Int64.init),
                            [1, Int64(Int32.max), Int64(Int32.min)], [2]])
            #expect(try shapeValue(try some(try t.union(typeSlot: 2, valueSlot: 3)))
                == [2] + utf8("one").map(Int64.init))
        }
        #expect(failure(mixed) == nil)
        let empty = withRoot(Fixtures.unionVectorEmpty, identifier: uvec) { t throws in
            let v = try some(try t.unionVector(typeSlot: 0, valueSlot: 1))
            let isEmpty = v.isEmpty
            #expect(isEmpty)
            #expect(isNone(try t.union(typeSlot: 2, valueSlot: 3)))
        }
        #expect(failure(empty) == nil)
        let absent = withRoot(Fixtures.unionVectorAbsent, identifier: uvec) { t throws in
            #expect(isNone(try t.unionVector(typeSlot: 0, valueSlot: 1)))
            #expect(try t.uint32(slot: 4) == 5)
        }
        #expect(failure(absent) == nil)
    }

    @Test("Swift-built union vector reads back element by element")
    func roundTrip() throws {
        let bytes = try mixedScene()
        let read = withRoot(bytes) { t throws in
            let v = try some(try t.unionVector(typeSlot: Scene.shapesType, valueSlot: Scene.shapes))
            #expect(v.count == 3)
            #expect(try v.tag(at: 0) == 1 && v.tag(at: 1) == 2 && v.tag(at: 2) == 1)
            #expect(try shapeValue(try some(try v.element(at: 2))) == [1, Int64(Int32.max), Int64(Int32.min)])
            #expect(throws: FlatBufferError.indexOutOfRange) { _ = try v.element(at: 3) }
            #expect(throws: FlatBufferError.indexOutOfRange) { _ = try v.element(at: -1) }
        }
        #expect(failure(read) == nil)
    }

    @Test("Tag without value, value without tag, explicit tag 0 with a value")
    func brokenPairs() throws {
        let tagOnly = sceneMessage { b throws(FlatBufferError) in
            try b.add(slot: Scene.singleType, value: UInt8(1), default: 0)
        }
        var target: Offset<PointK>?
        let valueOnly = sceneMessage(children: { b throws(FlatBufferError) in
            try b.startTable(fieldCount: 0)
            target = try b.endTable(as: PointK.self)
        }) { b throws(FlatBufferError) in
            try b.addOffset(slot: Scene.single, target: target!)
        }
        let zeroTag = sceneMessage(children: { b throws(FlatBufferError) in
            try b.startTable(fieldCount: 0)
            target = try b.endTable(as: PointK.self)
        }) { b throws(FlatBufferError) in
            try b.addOffset(slot: Scene.single, target: target!)
            try b.add(slot: Scene.singleType, value: UInt8(0), default: 1)  // forces a stored 0
        }
        for run in [tagOnly, valueOnly, zeroTag] {
            let bytes = try #require(run.bytes)
            let result = withRoot(bytes) { t throws in
                _ = try t.union(typeSlot: Scene.singleType, valueSlot: Scene.single)
            }
            #expect(failure(result) == .invalidUnion)
        }
    }

    @Test("Unknown tag is returned raw; its target is only range-checked")
    func unknownTag() throws {
        var member: UnionOffset<ShapeU>?
        let run = sceneMessage(children: { b throws(FlatBufferError) in
            let s = try b.createString(utf8("not a table").span)
            member = try UnionOffset(tag: 200, target: s.retagged() as Offset<LabelK>)
        }) { b throws(FlatBufferError) in
            try b.addUnion(typeSlot: Scene.singleType, valueSlot: Scene.single, value: member)
        }
        let bytes = try #require(run.bytes)
        let read = withRoot(bytes) { t throws in
            let u = try some(try t.union(typeSlot: Scene.singleType, valueSlot: Scene.single))
            #expect(u.tag == 200)
            // The binding's strict path: an unknown tag is unknownUnionTag.
            #expect(throws: FlatBufferError.unknownUnionTag) { try shapeValue(u) }
        }
        #expect(failure(read) == nil)
    }

    @Test("Wrong target kind is caught where the layout breaks")
    func wrongKind() throws {
        // Tag 2 (Label) on a Point whose slot 0 (x) holds a huge value: read
        // as Label.text it is a reference beyond the message.
        var member: UnionOffset<ShapeU>?
        let run = sceneMessage(children: { b throws(FlatBufferError) in
            let p = try pointShape(&b, 0x7FFF_0000, 1)
            member = try UnionOffset(tag: 2, target: Offset<LabelK>(distance: p.targetDistance))
        }) { b throws(FlatBufferError) in
            try b.addUnion(typeSlot: Scene.singleType, valueSlot: Scene.single, value: member)
        }
        let bytes = try #require(run.bytes)
        let read = withRoot(bytes) { t throws in
            let u = try some(try t.union(typeSlot: Scene.singleType, valueSlot: Scene.single))
            _ = try shapeValue(u)
        }
        #expect(failure(read) == .outOfBounds)
    }

    @Test("Union vector: one vector only, or different lengths")
    func vectorPairs() throws {
        var tags: Offset<VectorRef<UInt8>>?
        var values: Offset<VectorRef<TableRef<PointK>>>?
        func children(_ tagCount: Int, _ valueCount: Int) -> (inout FlatBufferBuilder<8>) throws(FlatBufferError) -> Void {
            { b throws(FlatBufferError) in
                try b.startTable(fieldCount: 0)
                let t = try b.endTable(as: PointK.self)
                values = try b.createTableVector(Array(repeating: t, count: valueCount).span)
                tags = try b.createVector(Array(repeating: UInt8(1), count: tagCount).span)
            }
        }
        let onlyTags = sceneMessage(children: children(1, 1)) { b throws(FlatBufferError) in
            try b.addOffset(slot: Scene.shapesType, target: tags!)
        }
        let onlyValues = sceneMessage(children: children(1, 1)) { b throws(FlatBufferError) in
            try b.addOffset(slot: Scene.shapes, target: values!)
        }
        let longer = sceneMessage(children: children(3, 2)) { b throws(FlatBufferError) in
            try b.addOffset(slot: Scene.shapesType, target: tags!)
            try b.addOffset(slot: Scene.shapes, target: values!)
        }
        let shorter = sceneMessage(children: children(1, 2)) { b throws(FlatBufferError) in
            try b.addOffset(slot: Scene.shapesType, target: tags!)
            try b.addOffset(slot: Scene.shapes, target: values!)
        }
        for run in [onlyTags, onlyValues, longer, shorter] {
            let bytes = try #require(run.bytes)
            let result = withRoot(bytes) { t throws in
                _ = try t.unionVector(typeSlot: Scene.shapesType, valueSlot: Scene.shapes)
            }
            #expect(failure(result) == .invalidUnion)
        }
    }

    /// The mixed scene with value word `index` and tag `index` replaced.
    func patched(word: UInt32?, tag: UInt8?, index: Int) throws -> [UInt8] {
        var bytes = try mixedScene()
        let positions = withRoot(bytes) { t throws in
            let v = try some(try t.unionVector(typeSlot: Scene.shapesType, valueSlot: Scene.shapes))
            return (v.valuesStart + 4 * index, v.tagsStart + index)
        }
        let (w, g) = try positions.get()
        if let word { put(word, at: w, in: &bytes) }
        if let tag { bytes[g] = tag }
        return bytes
    }

    @Test("NONE inside a union vector: zero word with tag 0, both ways checked")
    func noneElement() throws {
        // Written by another implementation (TS writes it); readable here.
        let none = try patched(word: 0, tag: 0, index: 1)
        let read = withRoot(none) { t throws in
            let v = try some(try t.unionVector(typeSlot: Scene.shapesType, valueSlot: Scene.shapes))
            let middle = isNone(try v.element(at: 1)), last = isNone(try v.element(at: 2))
            let tag = try v.tag(at: 1)
            #expect(middle && !last && tag == 0)
        }
        #expect(failure(read) == nil)
        // Tag 0 with a real reference, and a member tag with a zero word.
        for bytes in [try patched(word: nil, tag: 0, index: 1), try patched(word: 0, tag: nil, index: 1)] {
            let result = withRoot(bytes) { t throws in
                let v = try some(try t.unionVector(typeSlot: Scene.shapesType, valueSlot: Scene.shapes))
                _ = try v.element(at: 1)
            }
            #expect(failure(result) == .invalidUnion)
        }
        // Words 1…3 and beyond the end.
        for (word, expected) in [(UInt32(2), FlatBufferError.invalidOffset), (0x7FFF_FFF0, .outOfBounds)] {
            let bytes = try patched(word: word, tag: nil, index: 0)
            let result = withRoot(bytes) { t throws in
                let v = try some(try t.unionVector(typeSlot: Scene.shapesType, valueSlot: Scene.shapes))
                _ = try v.element(at: 0)
            }
            #expect(failure(result) == expected, "word \(word)")
        }
    }

    @Test("A single union's value word 0 is invalidUnion, not a reference")
    func zeroSingleWord() throws {
        var bytes = try mixedScene()
        let p = try withRoot(bytes) { t throws in
            try #require(try t.fieldPosition(slot: Scene.single, width: 4, alignment: 4))
        }.get()
        put(0, at: p, in: &bytes)
        let result = withRoot(bytes) { t throws in _ = try t.union(typeSlot: Scene.singleType, valueSlot: Scene.single) }
        #expect(failure(result) == .invalidUnion)
    }

    @Test("A required union reports NONE as missingRequiredField")
    func requiredUnion() throws {
        let run = sceneMessage { _ throws(FlatBufferError) in }
        let bytes = try #require(run.bytes)
        let result = withRoot(bytes) { t throws in _ = try t.requiredUnion(typeSlot: 2, valueSlot: 3) }
        #expect(failure(result) == .missingRequiredField)
    }
}

/// `#require` for `~Escapable` optionals: unwraps or fails the read.
func some<T: ~Escapable>(_ value: consuming T?) throws(FlatBufferError) -> T {
    guard let value else { throw .missingRequiredField }
    return value
}

/// `value == nil` for `~Escapable` optionals.
func isNone<T: ~Escapable>(_ value: consuming T?) -> Bool {
    guard value != nil else { return true }
    return false
}

extension Offset {
    /// Test-only: the same object under another kind marker.
    func retagged<Other>() -> Offset<Other> { Offset<Other>(distance: position) }
}
