import Testing
@testable import FlatBuffersCore
import TelemetryBindings

// Full verification (§3.4, RuntimeContract §2 row 5): every known field,
// every element, unions, required fields, UTF-8, unknown data of newer
// schemas, and the budgets.

let roomy = VerificationLimits(maxDepth: 16, maxObjects: 10_000, maxBytes: 1 << 20)

func verifyTelemetry<let D: Int>(
    _ bytes: [UInt8], depth _: Slots<D> = Slots<8>(), limits: VerificationLimits = roomy
) -> Result<VerificationSummary, FlatBufferError> {
    do throws(FlatBufferError) {
        return .success(try FlatBufferVerifier<TelemetrySchema, D>.verifyRoot(
            bytes.span, rootType: TelemetrySchema.frame, identifier: telemetryIdentifier, limits: limits))
    } catch {
        return .failure(error)
    }
}

func verify<S: VerificationSchema>(
    _: S.Type, _ bytes: [UInt8], root: Int = 0, identifier: FileIdentifier? = nil,
    limits: VerificationLimits = roomy
) -> Result<VerificationSummary, FlatBufferError> {
    do throws(FlatBufferError) {
        return .success(try FlatBufferVerifier<S, 8>.verifyRoot(
            bytes.span, rootType: root, identifier: identifier, limits: limits))
    } catch {
        return .failure(error)
    }
}

/// A Telemetry frame: device "gw", three readings labelled `labels`, the
/// tags `tags`, the event written by `event` (default: Alarm 503).
func telemetryMessage(
    labels: [String] = ["a", "b", "c"], tags: [String] = ["x", "y"],
    withDevice: Bool = true,
    event: ((inout FlatBufferBuilder<32>) throws(FlatBufferError) -> UnionOffset<EventUnion>?)? = nil
) -> BuildRun {
    build(Slots<32>(), capacity: 2048) { b throws(FlatBufferError) in
        var readings: [Offset<ReadingKind>] = []
        for (i, label) in labels.enumerated() {
            let s = try b.createString(utf8(label).span)
            readings.append(try Reading.create(builder: &b, sensor: UInt32(i), value: 1, label: s))
        }
        let vector = try b.createTableVector(readings.span)
        var tagOffsets: [Offset<StringRef>] = []
        for tag in tags { tagOffsets.append(try b.createString(utf8(tag).span)) }
        let tagVector = try b.createStringVector(tagOffsets.span)
        let name = try b.createString(utf8("gw").span)
        let device = try Device.create(builder: &b, name: name)
        let chosen: UnionOffset<EventUnion>?
        if let event {
            chosen = try event(&b)
        } else {
            let message = try b.createString(utf8("hot").span)
            chosen = try EventChoice.alarm(try Alarm.create(builder: &b, code: 503, message: message))
        }
        try Frame.start(&b)
        try Frame.addReadings(&b, vector)
        try Frame.addTags(&b, tagVector)
        if withDevice { try Frame.addDevice(&b, device) }
        try Frame.addEvent(&b, chosen)
        try b.finish(root: try b.endTable(as: FrameKind.self), identifier: telemetryIdentifier)
    }
}

/// Index of the only occurrence of `pattern` in `bytes`.
func onlyIndex(of pattern: [UInt8], in bytes: [UInt8]) throws -> Int {
    let hits = (0 ... bytes.count - pattern.count).filter { Array(bytes[$0 ..< $0 + pattern.count]) == pattern }
    try #require(hits.count == 1, "pattern \(pattern) found \(hits.count) times")
    return hits[0]
}

@Suite("Verifier: schema checks")
struct VerifierSchemaTests {
    @Test("Official Telemetry fixtures verify; summary counts every visit")
    func fixtures() throws {
        let full = try verifyTelemetry(Fixtures.telemetry).get()
        // Frame, stamp/position inline; name, tags (vector + 3 strings),
        // samples, path, readings (vector + 3 tables + 2 labels), device,
        // its name, parent, its name, event Alarm and message, calibration.
        #expect(full.objects == 21 && full.depth == 3 && full.unknownUnionTags == 0)
        let minimal = try verifyTelemetry(Fixtures.telemetryMinimal).get()
        #expect(minimal.objects == 4 && minimal.depth == 2)
    }

    @Test("Swift-built Telemetry verifies; size prefix and identifier are checked")
    func swiftBuilt() throws {
        let bytes = try #require(telemetryMessage().bytes)
        let summary = try verifyTelemetry(bytes).get()
        // Frame, readings vector, 3 readings, 3 labels, tags vector, 2 tags,
        // device, name, alarm, message.
        #expect(summary.objects == 15)
        let wrongID = FileIdentifier(0x58, 0x58, 0x58, 0x58)
        let other = Result { () throws(FlatBufferError) in
            try FlatBufferVerifier<TelemetrySchema, 8>.verifyRoot(
                bytes.span, rootType: TelemetrySchema.frame, identifier: wrongID, limits: roomy)
        }
        #expect(failure(other) == .invalidFileIdentifier)
    }

    @Test("Missing required fields: root child, nested string, union member string")
    func required() throws {
        let noDevice = try #require(telemetryMessage(withDevice: false).bytes)
        #expect(failure(verifyTelemetry(noDevice)) == .missingRequiredField)
        // Alarm without its required message, reached through the union.
        let bareAlarm = try #require(telemetryMessage(event: { b throws(FlatBufferError) in
            try b.startTable(fieldCount: Alarm.fieldCount)
            try b.add(slot: 0, value: UInt16(1), default: 0)
            return try EventChoice.alarm(try b.endTable(as: AlarmKind.self))
        }).bytes)
        #expect(failure(verifyTelemetry(bareAlarm)) == .missingRequiredField)
        // Without the schema the same message reads until the field is asked for.
        let read = withRoot(bareAlarm, identifier: telemetryIdentifier) { t throws in
            guard case .alarm(let alarm)? = try Frame(t).event() else { throw FlatBufferError.invalidUnion }
            _ = try alarm.message()
        }
        #expect(failure(read) == .missingRequiredField)
    }

    @Test("Invalid UTF-8 in the last string of a vector and of the last table")
    func lastElementUTF8() throws {
        // tags: last element "Z" → 0xFF.
        var bytes = try #require(telemetryMessage(tags: ["x", "y", "Z"]).bytes)
        #expect(failure(verifyTelemetry(bytes)) == nil)
        bytes[try onlyIndex(of: [1, 0, 0, 0, 0x5A, 0], in: bytes) + 4] = 0xFF
        #expect(failure(verifyTelemetry(bytes)) == .invalidUTF8)
        // readings: label of the last table "Q" → lone continuation byte.
        var labels = try #require(telemetryMessage(labels: ["a", "b", "Q"]).bytes)
        labels[try onlyIndex(of: [1, 0, 0, 0, 0x51, 0], in: labels) + 4] = 0x80
        #expect(failure(verifyTelemetry(labels)) == .invalidUTF8)
        // A terminator overwritten in the last tag.
        var noNul = try #require(telemetryMessage(tags: ["x", "y", "Z"]).bytes)
        noNul[try onlyIndex(of: [1, 0, 0, 0, 0x5A, 0], in: noNul) + 5] = 0x41
        #expect(failure(verifyTelemetry(noNul)) == .missingTerminator)
    }

    @Test("Wrong union target kind: an Alarm tag on a Reading table")
    func wrongKind() throws {
        let bytes = try #require(telemetryMessage(event: { b throws(FlatBufferError) in
            let r = try Reading.create(builder: &b, sensor: 0x7FFF_0000, value: 1e300)
            return try UnionOffset(tag: EventType.alarm.rawValue, target: r)
        }).bytes)
        // Alarm.message is read where Reading.value (8 bytes of 1e300) lies:
        // a reference far past the end.
        let error = failure(verifyTelemetry(bytes))
        #expect(error == .outOfBounds || error == .invalidOffset || error == .invalidAlignment)
        #expect(error != nil)
    }

    @Test("Unknown union tag: counted, its target only range-checked")
    func unknownTag() throws {
        var bytes = try #require(telemetryMessage(event: { b throws(FlatBufferError) in
            let s = try b.createString(utf8("opaque").span)
            return try UnionOffset(tag: 77, target: s.retagged() as Offset<AlarmKind>)
        }).bytes)
        let summary = try verifyTelemetry(bytes).get()
        #expect(summary.unknownUnionTags == 1)
        // The strict accessor refuses it; the lenient one returns it raw.
        let strict = withRoot(bytes, identifier: telemetryIdentifier) { t throws in _ = try Frame(t).strictEvent() }
        #expect(failure(strict) == .unknownUnionTag)
        let lenient = withRoot(bytes, identifier: telemetryIdentifier) { t throws in
            guard case .unknown(let tag)? = try Frame(t).event() else { throw FlatBufferError.invalidUnion }
            return tag
        }
        #expect(try lenient.get() == 77)
        // A value word past the end is still caught for an unknown tag.
        let p = try withRoot(bytes, identifier: telemetryIdentifier) { t throws in
            try #require(try t.fieldPosition(slot: 23, width: 4, alignment: 4))
        }.get()
        put(0x7FFF_0000, at: p, in: &bytes)
        #expect(failure(verifyTelemetry(bytes)) == .outOfBounds)
    }

    @Test("Newer data: unknown fields, enum values and union members (V1 reads V2)")
    func evolution() throws {
        let envl = FileIdentifier(0x45, 0x4E, 0x56, 0x4C)
        let old = try verify(EnvelopeTestSchema<1>.self, Fixtures.envelopeV2, identifier: envl).get()
        // message is a Pong, and one of three messages: not interpreted.
        #expect(old.unknownUnionTags == 2)
        let new = try verify(EnvelopeTestSchema<2>.self, Fixtures.envelopeV2, identifier: envl).get()
        #expect(new.unknownUnionTags == 0 && new.objects > old.objects)
        // The old reader keeps the new enum value raw and ignores `priority`.
        let level = withRoot(Fixtures.envelopeV2, identifier: envl) { t throws in try t.uint8(slot: 0) }
        #expect(try level.get() == 2)
        // The new schema reads the old buffer: priority default, all known.
        let back = try verify(EnvelopeTestSchema<2>.self, Fixtures.envelopeV1, identifier: envl).get()
        #expect(back.unknownUnionTags == 0)
    }

    @Test("Union vectors under the verifier: lengths, NONE word, bad element")
    func unionVectors() throws {
        let uvec = FileIdentifier(0x55, 0x56, 0x45, 0x43)
        for fixture in [Fixtures.unionVectorMixed, Fixtures.unionVectorEmpty, Fixtures.unionVectorAbsent] {
            #expect(failure(verify(SceneTestSchema.self, fixture, identifier: uvec)) == nil)
        }
        let reads = UnionReadTests()
        #expect(failure(verify(SceneTestSchema.self, try reads.patched(word: 0, tag: 0, index: 1))) == nil)
        #expect(failure(verify(SceneTestSchema.self, try reads.patched(word: nil, tag: 0, index: 1))) == .invalidUnion)
        #expect(failure(verify(SceneTestSchema.self, try reads.patched(word: 0, tag: nil, index: 2))) == .invalidUnion)
        // Unknown tag in a vector: counted, not interpreted.
        let unknown = try verify(SceneTestSchema.self, try reads.patched(word: nil, tag: 99, index: 2)).get()
        #expect(unknown.unknownUnionTags == 1)
        // A different count in the tags vector.
        var bytes = try reads.mixedScene()
        let tagsAt = try withRoot(bytes) { t throws in
            try some(try t.unionVector(typeSlot: 0, valueSlot: 1)).tagsStart
        }.get()
        put(2, at: tagsAt - 4, in: &bytes)
        #expect(failure(verify(SceneTestSchema.self, bytes)) == .invalidUnion)
    }

    @Test("A scalar field outside its table is caught by the verifier only")
    func scalarPosition() throws {
        var bytes = chain(2)
        // The root's vtable entry for `value` (slot 0) is moved past the object.
        let (entry, length) = try withRoot(bytes) { t throws in (t.vtablePosition + 4, t.objectLength) }.get()
        bytes[entry] = UInt8(length)
        bytes[entry + 1] = 0
        // Reading another field of the root does not touch slot 0.
        #expect(failure(withRoot(bytes) { t throws in _ = try t.has(slot: 2) }) == nil)
        #expect(failure(verify(NodeSchema.self, bytes)) == .invalidVTable)
    }

    @Test("A required inline struct that is absent is missingRequiredField")
    func requiredStruct() throws {
        // Frame.stamp (slot 14) declared required; telemetry_minimal has none.
        let tlmy = FileIdentifier(0x54, 0x4C, 0x4D, 0x59)
        #expect(failure(verify(RequiredStampSchema.self, Fixtures.telemetryMinimal, identifier: tlmy))
            == .missingRequiredField)
        #expect(failure(verify(RequiredStampSchema.self, Fixtures.telemetry, identifier: tlmy)) == nil)
    }

    @Test("Every reachable table is checked, not only the root")
    func deepCorruption() throws {
        // A soffset of the parent device's table pointing outside the message.
        var bytes = Fixtures.telemetry
        let position = try withRoot(bytes, identifier: telemetryIdentifier) { t throws -> Int in
            let device = try t.requiredTable(slot: 21)
            guard let p = try device.table(slot: 2) else { throw FlatBufferError.missingRequiredField }
            return p.position
        }.get()
        put(0x7FFF_FFF0, at: position, in: &bytes)
        // The root and the device still read; only the verifier reaches it.
        #expect(failure(withRoot(bytes, identifier: telemetryIdentifier) { t throws in
            _ = try Frame(t).device().name()
        }) == nil)
        #expect(failure(verifyTelemetry(bytes)) != nil)
    }
}

@Suite("Verifier: budgets")
struct VerifierBudgetTests {
    @Test("Exact budgets pass, one less fails with verificationLimit")
    func exact() throws {
        let s = try verifyTelemetry(Fixtures.telemetry).get()
        let exact = VerificationLimits(maxDepth: s.depth, maxObjects: s.objects, maxBytes: s.bytes)
        #expect(failure(verifyTelemetry(Fixtures.telemetry, limits: exact)) == nil)
        for limits in [
            VerificationLimits(maxDepth: s.depth - 1, maxObjects: s.objects, maxBytes: s.bytes),
            VerificationLimits(maxDepth: s.depth, maxObjects: s.objects - 1, maxBytes: s.bytes),
            VerificationLimits(maxDepth: s.depth, maxObjects: s.objects, maxBytes: s.bytes - 1),
        ] {
            #expect(failure(verifyTelemetry(Fixtures.telemetry, limits: limits)) == .verificationLimit, "\(limits)")
        }
    }

    @Test("Stack capacity D bounds the depth like maxDepth")
    func stackCapacity() throws {
        #expect(failure(verifyTelemetry(Fixtures.telemetry, depth: Slots<3>())) == nil)
        #expect(failure(verifyTelemetry(Fixtures.telemetry, depth: Slots<2>())) == .verificationLimit)
        #expect(failure(verifyTelemetry(Fixtures.telemetry, depth: Slots<0>())) == .verificationLimit)
    }

    @Test("Zero and negative budgets refuse at once")
    func degenerate() {
        for limits in [
            VerificationLimits(maxDepth: 0, maxObjects: 100, maxBytes: 10_000),
            VerificationLimits(maxDepth: 8, maxObjects: 0, maxBytes: 10_000),
            VerificationLimits(maxDepth: 8, maxObjects: 100, maxBytes: 0),
            VerificationLimits(maxDepth: -1, maxObjects: -1, maxBytes: -1),
            VerificationLimits(maxDepth: .min, maxObjects: .min, maxBytes: .min),
        ] {
            #expect(failure(verifyTelemetry(Fixtures.telemetryMinimal, limits: limits)) == .verificationLimit)
        }
        // Never both work budgets unlimited: a walk that stopped advancing
        // must fail here, not hang the suite.
        for huge in [VerificationLimits(maxDepth: .max, maxObjects: .max, maxBytes: 4096),
                     VerificationLimits(maxDepth: .max, maxObjects: 64, maxBytes: .max)] {
            #expect(failure(verifyTelemetry(Fixtures.telemetryMinimal, limits: huge)) == nil)
        }
    }

    @Test("One frame is 20 bytes: the stack costs D × 20 on every target")
    func frameSize() {
        // UInt32 × 4 + UInt16 + UInt8, no pointer-sized fields.
        #expect(MemoryLayout<VerificationFrame>.size == 19)
        #expect(MemoryLayout<VerificationFrame>.stride == 20)
    }

    @Test("A corrupt root fails before any budget is used")
    func corruptRoot() {
        #expect(failure(verifyTelemetry([0, 0, 0])) == .outOfBounds)
        #expect(failure(verifyTelemetry([UInt8](repeating: 0, count: 8))) != nil)
    }
}

@Suite("Verifier: string budgets come before the UTF-8 walk")
struct VerifierStringBudgetTests {
    /// A root with one string (slot 0) or a string vector (slot 1) whose
    /// last string is 100 bytes of ASCII, its last byte replaced on demand.
    func message(vector: Bool, corrupt: Bool) throws -> [UInt8] {
        let run = build(Slots<2>(), capacity: 512) { b throws(FlatBufferError) in
            let long = try b.createString([UInt8](repeating: 0x7A, count: 100).span)
            if vector {
                let short = try b.createString(utf8("ab").span)
                let strings = try b.createStringVector([short, short, long].span)
                try b.startTable(fieldCount: 2)
                try b.addOffset(slot: 1, target: strings)
            } else {
                try b.startTable(fieldCount: 2)
                try b.addOffset(slot: 0, target: long)
            }
            try b.finish(root: try b.endTable(as: SceneK.self))
        }
        var bytes = try #require(run.bytes)
        if corrupt {
            let last = try #require(bytes.lastIndex(of: 0x7A))
            bytes[last] = 0xFF
        }
        return bytes
    }

    @Test("One object or one byte short: verificationLimit; enough: invalidUTF8", arguments: [false, true])
    func order(vector: Bool) throws {
        let good = try message(vector: vector, corrupt: false)
        let bad = try message(vector: vector, corrupt: true)
        let s = try verify(TextSchema.self, good).get()
        #expect(s.objects == (vector ? 5 : 2))
        let exact = VerificationLimits(maxDepth: 4, maxObjects: s.objects, maxBytes: s.bytes)
        #expect(failure(verify(TextSchema.self, good, limits: exact)) == nil)
        #expect(failure(verify(TextSchema.self, bad, limits: exact)) == .invalidUTF8)
        let fewerObjects = VerificationLimits(maxDepth: 4, maxObjects: s.objects - 1, maxBytes: s.bytes)
        #expect(failure(verify(TextSchema.self, bad, limits: fewerObjects)) == .verificationLimit)
        let fewerBytes = VerificationLimits(maxDepth: 4, maxObjects: s.objects, maxBytes: s.bytes - 1)
        #expect(failure(verify(TextSchema.self, bad, limits: fewerBytes)) == .verificationLimit)
    }

    @Test("Bounds and the terminator are still checked before the budgets")
    func boundsFirst() throws {
        var bytes = try message(vector: false, corrupt: false)
        let last = try #require(bytes.lastIndex(of: 0x7A))
        bytes[last + 1] = 1
        let limits = VerificationLimits(maxDepth: 4, maxObjects: 1, maxBytes: 1 << 20)
        #expect(failure(verify(TextSchema.self, bytes, limits: limits)) == .missingTerminator)
    }
}

@Suite("Verifier: schema IDs are checked, never truncated")
struct VerifierIDTests {
    /// `ID` as the root, a child table, a union member, and the type of the
    /// table vector and union vector of a message that has all of them.
    func message() throws -> [UInt8] {
        let run = build(Slots<8>(), capacity: 256) { b throws(FlatBufferError) in
            try b.startTable(fieldCount: 0)
            let t = try b.endTable(as: PointK.self)
            let member = try UnionOffset<ShapeU>(tag: 1, target: t)
            let tables = try b.createTableVector([t].span)
            let unions = try b.createUnionVector([member].span)
            try b.startTable(fieldCount: 6)
            try b.addOffset(slot: 0, target: t)
            try b.addOffset(slot: 1, target: tables)
            try b.addUnion(typeSlot: 2, valueSlot: 3, value: member)
            try b.addUnionVector(typeSlot: 4, valueSlot: 5, vector: unions)
            try b.finish(root: try b.endTable(as: SceneK.self))
        }
        return try #require(run.bytes)
    }

    func check<let ID: Int>(_: Slots<ID>, expected: FlatBufferError?) throws {
        let bytes = try message()
        #expect(failure(verify(IDSchema<0, ID>.self, bytes)) == expected, "table")
        #expect(failure(verify(IDSchema<1, ID>.self, bytes)) == expected, "table vector")
        #expect(failure(verify(IDSchema<2, ID>.self, bytes)) == expected, "union member")
        #expect(failure(verify(IDSchema<3, ID>.self, bytes)) == expected, "union vector")
        #expect(failure(verify(IDSchema<4, ID>.self, bytes)) == expected, "union vector member")
        #expect(failure(verify(AnyRootSchema.self, bytes, root: ID)) == expected, "root")
    }

    @Test("65535 passes in every kind of frame; -1 and 65536 are verificationLimit")
    func range() throws {
        try check(Slots<65535>(), expected: nil)
        try check(Slots<65536>(), expected: .verificationLimit)
        try check(Slots< -1>(), expected: .verificationLimit)
    }

    @Test("The largest ID reaches the schema unchanged")
    func exactID() throws {
        // Type 65535 is the only one with a required field here.
        let bytes = try message()
        #expect(failure(verify(LastIDSchema.self, bytes, root: 65535)) == .missingRequiredField)
        #expect(failure(verify(LastIDSchema.self, bytes, root: 65534)) == nil)
    }
}

// MARK: - Test schemas

/// Type 0: `text:string` (slot 0), `texts:[string]` (slot 1).
enum TextSchema: VerificationSchema {
    static func field(of type: Int, at index: Int) -> FieldRule? {
        switch index {
        case 0: return .string(slot: 0)
        case 1: return .stringVector(slot: 1)
        default: return nil
        }
    }
    static func unionMember(of union: Int, tag: UInt8) -> Int? { nil }
}

/// The root (type 0) has one known field, of the frame kind `Place`, whose
/// schema ID is `ID`. Places 2 and 4 return `ID` as the union member.
enum IDSchema<let Place: Int, let ID: Int>: VerificationSchema {
    static func field(of type: Int, at index: Int) -> FieldRule? {
        guard type == 0, index == 0 else { return nil }
        switch Place {
        case 0: return .table(slot: 0, type: ID)
        case 1: return .tableVector(slot: 1, type: ID)
        case 2: return .union(typeSlot: 2, valueSlot: 3, union: 0)
        case 3: return .unionVector(typeSlot: 4, valueSlot: 5, union: ID)
        default: return .unionVector(typeSlot: 4, valueSlot: 5, union: 0)
        }
    }
    static func unionMember(of union: Int, tag: UInt8) -> Int? {
        Place == 3 ? 1 : ID
    }
}

/// No known fields in any type.
enum AnyRootSchema: VerificationSchema {
    static func field(of type: Int, at index: Int) -> FieldRule? { nil }
    static func unionMember(of union: Int, tag: UInt8) -> Int? { nil }
}

/// Only type 65535 has a field: a required string the test message lacks.
enum LastIDSchema: VerificationSchema {
    static func field(of type: Int, at index: Int) -> FieldRule? {
        type == 65535 && index == 0 ? .string(slot: 9, required: true) : nil
    }
    static func unionMember(of union: Int, tag: UInt8) -> Int? { nil }
}

/// Evolution/EnvelopeV1.fbs (Version 1) and EnvelopeV2.fbs (Version 2).
enum EnvelopeTestSchema<let Version: Int>: VerificationSchema {
    static func field(of type: Int, at index: Int) -> FieldRule? {
        switch (type, index) {
        case (0, 0): return .scalar(slot: 0, width: 1)
        case (0, 1): return .union(typeSlot: 1, valueSlot: 2, union: 0)
        case (0, 2): return .unionVector(typeSlot: 3, valueSlot: 4, union: 0)
        case (0, 3) where Version >= 2: return .scalar(slot: 5, width: 2)
        case (1, 0), (2, 0): return .scalar(slot: 0, width: 4)
        case (2, 1): return .string(slot: 1)
        default: return nil
        }
    }

    static func unionMember(of union: Int, tag: UInt8) -> Int? {
        switch tag {
        case 1: return 1
        case 2 where Version >= 2: return 2
        default: return nil
        }
    }
}

/// Telemetry's Frame with only `stamp`, declared required.
enum RequiredStampSchema: VerificationSchema {
    static func field(of type: Int, at index: Int) -> FieldRule? {
        index == 0 ? .structure(slot: 14, size: 16, alignment: 8, required: true) : nil
    }
    static func unionMember(of union: Int, tag: UInt8) -> Int? { nil }
}

/// UnionVector.fbs: 0 Scene, 1 Point, 2 Label; union 0 Shape.
enum SceneTestSchema: VerificationSchema {
    static func field(of type: Int, at index: Int) -> FieldRule? {
        switch (type, index) {
        case (0, 0): return .unionVector(typeSlot: 0, valueSlot: 1, union: 0)
        case (0, 1): return .union(typeSlot: 2, valueSlot: 3, union: 0)
        case (0, 2): return .scalar(slot: 4, width: 4)
        case (1, 0), (1, 1): return .scalar(slot: index, width: 4)
        case (2, 0): return .string(slot: 0)
        default: return nil
        }
    }

    static func unionMember(of union: Int, tag: UInt8) -> Int? {
        tag == 1 || tag == 2 ? Int(tag) : nil
    }
}
