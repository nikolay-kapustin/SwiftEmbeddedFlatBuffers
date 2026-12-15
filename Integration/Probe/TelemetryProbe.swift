// Stage 5 probe: Telemetry.fbs through its generator-style bindings on the
// target. Builds the same message as FixtureTool's `telemetry` case, runs the
// full verifier and compares its summary with the host's, checks exact
// budgets (one less fails) and stops an exponential DAG at the object budget,
// then reads the union and the vectors back. Measured for the stack budget.

import FlatBuffersCore
import TelemetryBindings

/// Host values for the same message (FixtureTool, Swift-built `telemetry`):
/// the verifier must count identically on 32-bit targets.
let hostSize = 536
let hostObjects = 21
let hostBytes = 505
let hostDepth = 3

/// Writes `text` as a string without any heap use.
func string<let N: Int>(_ b: inout FlatBufferBuilder<N>, _ text: StaticString) throws(FlatBufferError) -> Offset<StringRef> {
    let result = text.withUTF8Buffer { buffer -> Result<Offset<StringRef>, FlatBufferError> in
        do throws(FlatBufferError) {
            return .success(try b.createString(buffer.span))
        } catch {
            return .failure(error)
        }
    }
    return try result.get()
}

func telemetryReading<let N: Int>(
    _ b: inout FlatBufferBuilder<N>, sensor: UInt32, value: Float64, label: StaticString?
) throws(FlatBufferError) -> Offset<ReadingKind> {
    var text: Offset<StringRef>? = nil
    if let label { text = try string(&b, label) }
    return try Reading.create(builder: &b, sensor: sensor, value: value, label: text)
}

/// Same calls in the same order as `encodeTelemetry` in Stage5Cases.swift.
func buildTelemetry<let N: Int>(_ b: inout FlatBufferBuilder<N>) throws(FlatBufferError) {
    let rootName = try string(&b, "root")
    let parent = try Device.create(builder: &b, name: rootName, serial: 1)
    let gwName = try string(&b, "gw")
    let device = try Device.create(builder: &b, name: gwName, serial: 42, parent: parent)
    let message = try string(&b, "overheat")
    let alarm = try Alarm.create(builder: &b, code: 503, message: message)
    let r1 = try telemetryReading(&b, sensor: 1, value: 20.5, label: "t")
    let r2 = try telemetryReading(&b, sensor: 2, value: -0.0, label: nil)
    let r3 = try telemetryReading(&b, sensor: 3, value: 1e300, label: "")
    var readings = InlineArray<3, Offset<ReadingKind>>(repeating: r1)
    readings[1] = r2
    readings[2] = r3
    let readingVector = try b.createTableVector(readings.span)
    var path = InlineArray<2, StructBuffer<12>>(repeating: try StructBuffer<12>())
    try Vec3.write(into: &path[0], x: 0, y: 0, z: 0)
    try Vec3.write(into: &path[1], x: -1, y: 1, z: 3.5)
    let pathVector = try b.createStructVector(path.span, alignment: Vec3.alignment, as: Vec3Kind.self)
    var samples = InlineArray<3, Int16>(repeating: 0)
    samples[0] = .min
    samples[2] = .max
    let sampleVector = try b.createVector(samples.span)
    let t0 = try string(&b, "")
    let nul: InlineArray<3, UInt8> = [0x61, 0x00, 0x62]
    let t1 = try b.createString(nul.span)
    let t2 = try string(&b, "日本")
    var tags = InlineArray<3, Offset<StringRef>>(repeating: t0)
    tags[1] = t1
    tags[2] = t2
    let tagVector = try b.createStringVector(tags.span)
    let name = try string(&b, "probe-α")
    let calibration = try Calibration.create(builder: &b, offset: 0.5)
    let event = try EventChoice.alarm(alarm)

    var stamp = try StructBuffer<16>()
    var position = try StructBuffer<12>()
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
    try Frame.addTags(&b, tagVector)
    try Frame.addSamples(&b, sampleVector)
    try Frame.addPath(&b, pathVector)
    try Frame.addReadings(&b, readingVector)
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

/// `Frame.verify` with explicit budgets; `verificationLimit` as `false`.
func fits(_ bytes: Span<UInt8>, depth: Int, objects: Int, size: Int) throws(FlatBufferError) -> Bool {
    do throws(FlatBufferError) {
        _ = try Frame.verify(bytes, limits: VerificationLimits(maxDepth: depth, maxObjects: objects, maxBytes: size))
        return true
    } catch {
        guard error == .verificationLimit else { throw error }
        return false
    }
}

/// Returns `input + 1`, `0x8000_0000 | code` or `0xFFFF_FF3x`.
@_cdecl("fb_probe_telemetry")
public func fbProbeTelemetry(_ input: UInt32) -> UInt32 {
    var storage = InlineArray<640, UInt8>(repeating: 0)
    do throws(FlatBufferError) {
        var builder = try FlatBufferBuilder<25>(storage.mutableSpan)
        try buildTelemetry(&builder)
        let bytes = try builder.finishedBytes()
        guard bytes.count == hostSize else { return 0xFFFF_FF30 }

        let summary = try Frame.verify(
            bytes, limits: VerificationLimits(maxDepth: 8, maxObjects: 64, maxBytes: 4096))
        guard summary.objects == hostObjects, summary.bytes == hostBytes,
              summary.depth == hostDepth, summary.unknownUnionTags == 0 else { return 0xFFFF_FF31 }
        guard try fits(bytes, depth: hostDepth, objects: hostObjects, size: hostBytes),
              try !fits(bytes, depth: hostDepth &- 1, objects: hostObjects, size: hostBytes),
              try !fits(bytes, depth: hostDepth, objects: hostObjects &- 1, size: hostBytes),
              try !fits(bytes, depth: hostDepth, objects: hostObjects, size: hostBytes &- 1)
        else { return 0xFFFF_FF32 }

        let frame = try Frame.root(from: bytes)
        guard case .alarm(let alarm)? = try frame.strictEvent(), try alarm.code() == 503 else { return 0xFFFF_FF33 }
        guard let readings = try frame.readings(), readings.count == 3,
              try Reading(try readings.table(at: 2)).value().bitPattern == 0x7E37_E43C_8800_759C
        else { return 0xFFFF_FF34 }
        guard try frame.device().parent()?.serial() == 1 else { return 0xFFFF_FF35 }
        guard try dagStops() else { return 0xFFFF_FF36 }
        return input &+ 1
    } catch {
        return 0x8000_0000 | UInt32(error.rawValue)
    }
}

// MARK: - Exponential DAG

enum NodeKind: TableKind {}

/// `table Node { value:uint; children:[Node]; }`, a cyclic schema.
enum NodeRules: VerificationSchema {
    static func field(of type: Int, at index: Int) -> FieldRule? {
        switch index {
        case 0: return .scalar(slot: 0, width: 4)
        case 1: return .tableVector(slot: 1, type: 0)
        default: return nil
        }
    }
    static func unionMember(of union: Int, tag: UInt8) -> Int? { nil }
}

/// Six levels of 16 references to the level below: 16⁶ visits in about
/// 700 bytes. The object budget stops it after exactly 5000 visits.
func dagStops() throws(FlatBufferError) -> Bool {
    var storage = InlineArray<1024, UInt8>(repeating: 0)
    var b = try FlatBufferBuilder<2>(storage.mutableSpan)
    try b.startTable(fieldCount: 2)
    try b.add(slot: 0, value: UInt32(0), default: 0)
    var below = try b.endTable(as: NodeKind.self)
    var level: UInt32 = 1
    while level <= 6 {
        let children = try b.createTableVector(InlineArray<16, Offset<NodeKind>>(repeating: below).span)
        try b.startTable(fieldCount: 2)
        try b.add(slot: 0, value: level, default: 0)
        try b.addOffset(slot: 1, target: children)
        below = try b.endTable(as: NodeKind.self)
        level &+= 1
    }
    try b.finish(root: below)
    do throws(FlatBufferError) {
        _ = try FlatBufferVerifier<NodeRules, 16>.verifyRoot(
            try b.finishedBytes(), rootType: 0,
            limits: VerificationLimits(maxDepth: 16, maxObjects: 5000, maxBytes: .max))
        return false
    } catch {
        return error == .verificationLimit
    }
}
