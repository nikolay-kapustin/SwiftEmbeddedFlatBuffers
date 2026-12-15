// Stage 5 interop cases of FixtureTool: Telemetry.fbs through its
// generator-style bindings, union evolution (Evolution/Envelope*.fbs) and
// union vectors (UnionVector.fbs). Every `check` also runs the full
// verifier with the case's schema.

import FlatBuffersCore
import TelemetryBindings

let envelopeID = FileIdentifier(0x45, 0x4E, 0x56, 0x4C) // "ENVL"
let unionVectorID = FileIdentifier(0x55, 0x56, 0x45, 0x43) // "UVEC"

/// Generous budgets for the fixtures; the tests exercise the limits.
let fixtureLimits = VerificationLimits(maxDepth: 8, maxObjects: 256, maxBytes: 1 << 16)

func need<T: ~Escapable>(_ value: consuming T?, _ what: String) throws -> T {
    guard let value else { throw Mismatch(description: "\(what) absent") }
    return value
}

/// The bytes of a present string, `nil` for an absent one.
func optionalBytes(_ view: consuming FBStringView?) -> [UInt8]? {
    guard let view else { return nil }
    return bytes(view)
}

// MARK: - Telemetry.fbs

func encodeReading<let N: Int>(
    _ b: inout FlatBufferBuilder<N>, sensor: UInt32, value: Float64, label: String?
) throws(FlatBufferError) -> Offset<ReadingKind> {
    var text: Offset<StringRef>? = nil
    if let label { text = try b.createString(Array(label.utf8).span) }
    return try Reading.create(builder: &b, sensor: sensor, value: value, label: text)
}

func encodeTelemetry(_ b: inout FlatBufferBuilder<32>) throws(FlatBufferError) {
    let rootName = try b.createString(Array("root".utf8).span)
    let parent = try Device.create(builder: &b, name: rootName, serial: 1)
    let gwName = try b.createString(Array("gw".utf8).span)
    let device = try Device.create(builder: &b, name: gwName, serial: 42, parent: parent)
    let message = try b.createString(Array("overheat".utf8).span)
    let alarm = try Alarm.create(builder: &b, code: 503, message: message)
    let r1 = try encodeReading(&b, sensor: 1, value: 20.5, label: "t")
    let r2 = try encodeReading(&b, sensor: 2, value: -0.0, label: nil)
    let r3 = try encodeReading(&b, sensor: 3, value: 1e300, label: "")
    let readings = try b.createTableVector([r1, r2, r3].span)
    var p0 = try StructBuffer<12>(), p1 = try StructBuffer<12>()
    try Vec3.write(into: &p0, x: 0, y: 0, z: 0)
    try Vec3.write(into: &p1, x: -1, y: 1, z: 3.5)
    let path = try b.createStructVector([p0, p1].span, alignment: Vec3.alignment, as: Vec3Kind.self)
    let samples = try b.createVector([Int16.min, 0, Int16.max].span)
    let t0 = try b.createString([UInt8]().span)
    let t1 = try b.createString([0x61, 0x00, 0x62].span)
    let t2 = try b.createString(Array("日本".utf8).span)
    let tags = try b.createStringVector([t0, t1, t2].span)
    let name = try b.createString(Array("probe-α".utf8).span)
    let calibration = try Calibration.create(builder: &b, offset: 0.5)
    let event = try EventChoice.alarm(alarm)

    var stamp = try StructBuffer<16>(), position = try StructBuffer<12>()
    try Stamp.write(into: &stamp, seconds: 9_007_199_254_740_993, nanos: 999_999_999)
    try Vec3.write(into: &position, x: 1, y: -2.5, z: 0.125)

    try Frame.start(&b)
    try Frame.addStamp(&b, &stamp)
    try Frame.addI64(&b, .min)
    try Frame.addU64(&b, .max)
    try Frame.addF64(&b, 1.5)
    try Frame.addPosition(&b, &position)
    try Frame.addI32(&b, .min)
    try Frame.addU32(&b, .max)
    try Frame.addF32(&b, -0.0)
    try Frame.addLimit(&b, 0)
    try Frame.addName(&b, name)
    try Frame.addTags(&b, tags)
    try Frame.addSamples(&b, samples)
    try Frame.addPath(&b, path)
    try Frame.addReadings(&b, readings)
    try Frame.addDevice(&b, device)
    try Frame.addEvent(&b, event)
    try Frame.addCalibration(&b, calibration)
    try Frame.addI16(&b, .min)
    try Frame.addU16(&b, .max)
    try Frame.addB(&b, true)
    try Frame.addI8(&b, .min)
    try Frame.addU8(&b, .max)
    try Frame.addMode(&b, .fault)
    try Frame.addBattery(&b, 0)
    let root = try Frame.end(&b)
    try Frame.finish(builder: &b, root: root)
}

func checkTelemetry(_ t: TableReader) throws {
    let f = Frame(t)
    try expect(try f.b() == true && f.i8() == .min && f.u8() == .max, "8-bit")
    try expect(try f.i16() == .min && f.u16() == .max, "16-bit")
    try expect(try f.i32() == .min && f.u32() == .max, "32-bit")
    try expect(try f.i64() == .min && f.u64() == .max, "64-bit")
    // flatc drops -0.0 of f32 (equal to the default); Swift keeps the sign.
    try expect(try f.f32() == 0 && f.f64() == 1.5, "floats")
    try expect(try f.mode() == .fault && f.limit() == 0 && f.battery() == 0, "mode, limit, battery")
    let stamp = try need(try f.stamp(), "stamp")
    try expect(try stamp.seconds() == 9_007_199_254_740_993 && stamp.nanos() == 999_999_999, "stamp")
    let position = try need(try f.position(), "position")
    try expect(try position.x() == 1 && position.y() == -2.5 && position.z() == 0.125, "position")
    try expect(bytes(try need(try f.name(), "name")) == Array("probe-α".utf8), "name")
    let tags = try need(try f.tags(), "tags")
    try expect(try (0 ..< tags.count).map { bytes(try tags.string(at: $0)) }
        == [[], [0x61, 0x00, 0x62], Array("日本".utf8)], "tags")
    let samples = try need(try f.samples(), "samples")
    try expect(try (0 ..< samples.count).map { try samples.element(at: $0) } == [.min, 0, .max], "samples")
    let path = try need(try f.path(), "path")
    let points = try (0 ..< path.count).map { i in
        let v = Vec3(try path.structElement(at: i))
        return [try v.x(), try v.y(), try v.z()]
    }
    try expect(points == [[0, 0, 0], [-1, 1, 3.5]], "path")
    let readings = try need(try f.readings(), "readings")
    try expect(readings.count == 3, "readings count")
    let expected: [(UInt32, Float64, [UInt8]?)] = [(1, 20.5, Array("t".utf8)), (2, 0, nil), (3, 1e300, [])]
    for (i, e) in expected.enumerated() {
        let r = Reading(try readings.table(at: i))
        let label = try optionalBytes(r.label())
        try expect(try r.sensor() == e.0 && r.value() == e.1 && label == e.2, "reading \(i)")
    }
    let device = try f.device()
    try expect(bytes(try device.name()) == Array("gw".utf8) && device.serial() == 42, "device")
    let parent = try need(try device.parent(), "parent")
    try expect(bytes(try parent.name()) == Array("root".utf8) && parent.serial() == 1, "parent")
    try expect(try parent.parent() == nil, "parent.parent present")
    try expect(try f.eventType() == .alarm, "event type")
    switch try need(try f.strictEvent(), "event") {
    case .alarm(let alarm):
        try expect(try alarm.code() == 503 && bytes(try alarm.message()) == Array("overheat".utf8), "alarm")
    default:
        throw Mismatch(description: "event is not an Alarm")
    }
    let calibration = try need(try f.calibration(), "calibration")
    try expect(try calibration.offset() == 0.5 && calibration.gain() == 1, "calibration")
}

func encodeTelemetryMinimal(_ b: inout FlatBufferBuilder<32>) throws(FlatBufferError) {
    let reading = try Reading.create(builder: &b, sensor: 7)
    let name = try b.createString([UInt8]().span)
    let device = try Device.create(builder: &b, name: name)
    try Frame.start(&b)
    try Frame.addDevice(&b, device)
    try Frame.addEvent(&b, try EventChoice.reading(reading))
    let root = try Frame.end(&b)
    try Frame.finish(builder: &b, root: root)
}

func checkTelemetryMinimal(_ t: TableReader) throws {
    let f = Frame(t)
    try expect(try f.b() == false && f.i64() == 0 && f.u64() == 0 && f.f64() == 0, "defaults")
    try expect(try f.mode() == .active && f.limit() == 100 && f.battery() == nil, "non-zero defaults")
    try expect(try f.stamp() == nil && f.position() == nil && f.name() == nil, "absent struct, string")
    try expect(try f.tags() == nil && f.samples() == nil && f.path() == nil && f.readings() == nil, "absent vectors")
    try expect(try f.calibration() == nil, "calibration present")
    try expect(try f.device().name().count == 0 && f.device().parent() == nil, "device")
    switch try need(try f.event(), "event") {
    case .reading(let r):
        try expect(try r.sensor() == 7 && r.value() == 0 && r.label() == nil, "reading")
    default:
        throw Mismatch(description: "event is not a Reading")
    }
}

// MARK: - Evolution/EnvelopeV1.fbs, EnvelopeV2.fbs

enum PingKind: TableKind {}
enum PongKind: TableKind {}
enum EnvelopeKind: TableKind {}
enum MessageUnion {}

/// Both envelope versions: V1 knows tag 1 (Ping), V2 also tag 2 (Pong).
enum EnvelopeSchema<let Version: Int>: VerificationSchema {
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

func ping<let N: Int>(_ b: inout FlatBufferBuilder<N>, _ seq: UInt32) throws(FlatBufferError) -> UnionOffset<MessageUnion> {
    try b.startTable(fieldCount: 1)
    try b.add(slot: 0, value: seq, default: 0)
    return try UnionOffset(tag: 1, target: try b.endTable(as: PingKind.self))
}

func pong<let N: Int>(
    _ b: inout FlatBufferBuilder<N>, _ seq: UInt32, _ note: String
) throws(FlatBufferError) -> UnionOffset<MessageUnion> {
    let text = try b.createString(Array(note.utf8).span)
    try b.startTable(fieldCount: 2)
    try b.addOffset(slot: 1, target: text)
    try b.add(slot: 0, value: seq, default: 0)
    return try UnionOffset(tag: 2, target: try b.endTable(as: PongKind.self))
}

func encodeEnvelopeV1(_ b: inout FlatBufferBuilder<32>) throws(FlatBufferError) {
    let m2 = try ping(&b, 2), m3 = try ping(&b, 3)
    let messages = try b.createUnionVector([m2, m3].span)
    let message = try ping(&b, 1)
    try b.startTable(fieldCount: 5)
    try b.addUnion(typeSlot: 1, valueSlot: 2, value: message)
    try b.addUnionVector(typeSlot: 3, valueSlot: 4, vector: messages)
    try b.add(slot: 0, value: UInt8(1), default: 0)
    try b.finish(root: try b.endTable(as: EnvelopeKind.self), identifier: envelopeID)
}

func encodeEnvelopeV2(_ b: inout FlatBufferBuilder<32>) throws(FlatBufferError) {
    let m1 = try ping(&b, 11), m2 = try pong(&b, 12, "x"), m3 = try ping(&b, 13)
    let messages = try b.createUnionVector([m1, m2, m3].span)
    let message = try pong(&b, 10, "new")
    try b.startTable(fieldCount: 6)
    try b.addUnion(typeSlot: 1, valueSlot: 2, value: message)
    try b.addUnionVector(typeSlot: 3, valueSlot: 4, vector: messages)
    try b.add(slot: 5, value: UInt16(9), default: 5)
    try b.add(slot: 0, value: UInt8(2), default: 0)
    try b.finish(root: try b.endTable(as: EnvelopeKind.self), identifier: envelopeID)
}

/// `(tag, seq, note)` of a present message.
func message(_ u: borrowing UnionReader) throws -> (UInt8, UInt32, [UInt8]?) {
    let t = try u.table()
    let note = u.tag == 2 ? try optionalBytes(t.string(slot: 1)) : nil
    return (u.tag, try t.uint32(slot: 0), note)
}

func checkEnvelope(_ t: TableReader, level: UInt8, single: (UInt8, UInt32, [UInt8]?),
                   list: [(UInt8, UInt32, [UInt8]?)], priority: UInt16) throws {
    try expect(try t.uint8(slot: 0) == level, "level")
    let one = try message(try need(try t.union(typeSlot: 1, valueSlot: 2), "message"))
    try expect(one.0 == single.0 && one.1 == single.1 && one.2 == single.2, "message")
    let v = try need(try t.unionVector(typeSlot: 3, valueSlot: 4), "messages")
    try expect(v.count == list.count, "messages count")
    for (i, e) in list.enumerated() {
        let m = try message(try need(try v.element(at: i), "messages[\(i)]"))
        try expect(m.0 == e.0 && m.1 == e.1 && m.2 == e.2, "messages[\(i)]")
    }
    try expect(try t.uint16(slot: 5, default: 5) == priority, "priority")
}

// MARK: - UnionVector.fbs

enum ShapeUnion {}
enum PointKind: TableKind {}
enum LabelKind: TableKind {}
enum SceneKind: TableKind {}

enum SceneSchema: VerificationSchema {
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

func point<let N: Int>(_ b: inout FlatBufferBuilder<N>, _ x: Int32, _ y: Int32) throws(FlatBufferError) -> UnionOffset<ShapeUnion> {
    try b.startTable(fieldCount: 2)
    try b.add(slot: 0, value: x, default: 0)
    try b.add(slot: 1, value: y, default: 0)
    return try UnionOffset(tag: 1, target: try b.endTable(as: PointKind.self))
}

func label<let N: Int>(_ b: inout FlatBufferBuilder<N>, _ text: String) throws(FlatBufferError) -> UnionOffset<ShapeUnion> {
    let s = try b.createString(Array(text.utf8).span)
    try b.startTable(fieldCount: 1)
    try b.addOffset(slot: 0, target: s)
    return try UnionOffset(tag: 2, target: try b.endTable(as: LabelKind.self))
}

func encodeScene(
    _ b: inout FlatBufferBuilder<32>, id: UInt32, shapes: [UnionOffset<ShapeUnion>]?,
    single: UnionOffset<ShapeUnion>?
) throws(FlatBufferError) {
    var vector: UnionVectorOffset<ShapeUnion>? = nil
    if let shapes { vector = try b.createUnionVector(shapes.span) }
    try b.startTable(fieldCount: 5)
    if let vector { try b.addUnionVector(typeSlot: 0, valueSlot: 1, vector: vector) }
    try b.addUnion(typeSlot: 2, valueSlot: 3, value: single)
    try b.add(slot: 4, value: id, default: 0)
    try b.finish(root: try b.endTable(as: SceneKind.self), identifier: unionVectorID)
}

/// A shape as `[tag, x, y]` or `[tag] + text bytes`.
func shape(_ u: borrowing UnionReader) throws -> [Int64] {
    let t = try u.table()
    switch u.tag {
    case 1: return [1, Int64(try t.int32(slot: 0)), Int64(try t.int32(slot: 1))]
    case 2: return [2] + bytes(try need(try t.string(slot: 0), "text")).map(Int64.init)
    default: throw Mismatch(description: "unknown shape tag \(u.tag)")
    }
}

func checkScene(_ t: TableReader, id: UInt32, shapes: [[Int64]]?, single: [Int64]?) throws {
    try expect(try t.uint32(slot: 4) == id, "id")
    if let shapes {
        let v = try need(try t.unionVector(typeSlot: 0, valueSlot: 1), "shapes")
        try expect(v.count == shapes.count, "shapes count")
        for (i, e) in shapes.enumerated() {
            try expect(try shape(try need(try v.element(at: i), "shapes[\(i)]")) == e, "shapes[\(i)]")
        }
    } else {
        try expect(try t.unionVector(typeSlot: 0, valueSlot: 1) == nil, "shapes present")
    }
    if let single {
        try expect(try shape(try need(try t.union(typeSlot: 2, valueSlot: 3), "single")) == single, "single")
    } else {
        try expect(try t.union(typeSlot: 2, valueSlot: 3) == nil, "single present")
    }
}

func text(_ s: String) -> [Int64] { Array(s.utf8).map(Int64.init) }

// MARK: - Cases

func verified<S: VerificationSchema & SendableMetatype>(
    _: S.Type, root: Int = 0, _ id: FileIdentifier
) -> @Sendable (Span<UInt8>) throws(FlatBufferError) -> VerificationSummary {
    { bytes throws(FlatBufferError) in
        try FlatBufferVerifier<S, 8>.verifyRoot(bytes, rootType: root, identifier: id, limits: fixtureLimits)
    }
}

let stage5Cases: [Case] = [
    Case(name: "telemetry", framing: .plain, identifier: telemetryIdentifier,
         encode: encodeTelemetry, check: checkTelemetry,
         verify: verified(TelemetrySchema.self, root: TelemetrySchema.frame, telemetryIdentifier)),
    Case(name: "telemetry_minimal", framing: .plain, identifier: telemetryIdentifier,
         encode: encodeTelemetryMinimal, check: checkTelemetryMinimal,
         verify: verified(TelemetrySchema.self, root: TelemetrySchema.frame, telemetryIdentifier)),
    Case(name: "envelope_v1", framing: .plain, identifier: envelopeID,
         encode: encodeEnvelopeV1,
         check: { t in try checkEnvelope(t, level: 1, single: (1, 1, nil), list: [(1, 2, nil), (1, 3, nil)], priority: 5) },
         verify: verified(EnvelopeSchema<1>.self, envelopeID)),
    Case(name: "envelope_v2", framing: .plain, identifier: envelopeID,
         encode: encodeEnvelopeV2,
         check: { t in
             try checkEnvelope(t, level: 2, single: (2, 10, Array("new".utf8)),
                               list: [(1, 11, nil), (2, 12, Array("x".utf8)), (1, 13, nil)], priority: 9)
         },
         verify: verified(EnvelopeSchema<2>.self, envelopeID)),
    Case(name: "union_vector_empty", framing: .plain, identifier: unionVectorID,
         encode: { b throws(FlatBufferError) in try encodeScene(&b, id: 1, shapes: [], single: nil) },
         check: { t in try checkScene(t, id: 1, shapes: [], single: nil) },
         verify: verified(SceneSchema.self, unionVectorID)),
    Case(name: "union_vector_mixed", framing: .plain, identifier: unionVectorID,
         encode: { b throws(FlatBufferError) in
             let s0 = try point(&b, 1, -2), s1 = try label(&b, "alpha")
             let s2 = try point(&b, .max, .min), s3 = try label(&b, "")
             let one = try label(&b, "one")
             try encodeScene(&b, id: 2, shapes: [s0, s1, s2, s3], single: one)
         },
         check: { t in
             try checkScene(t, id: 2, shapes: [[1, 1, -2], [2] + text("alpha"), [1, 2147483647, -2147483648], [2]],
                            single: [2] + text("one"))
         },
         verify: verified(SceneSchema.self, unionVectorID)),
    Case(name: "union_vector_absent", framing: .plain, identifier: unionVectorID,
         encode: { b throws(FlatBufferError) in try encodeScene(&b, id: 5, shapes: nil, single: nil) },
         check: { t in try checkScene(t, id: 5, shapes: nil, single: nil) },
         verify: verified(SceneSchema.self, unionVectorID)),
]
