// Swift side of the Wasm ↔ JS exchange module: typed throws become status
// codes here (0 = success, otherwise FlatBufferError.rawValue). Spans exist
// only during a call; the memory belongs to exports.c.
// Messages are numbered as in `Fixture` (Integration/Fixtures): all 15 files of
// Interop/fixtures. The number also selects schema, version and framing.

import FixtureSchemas
import FlatBuffersCore
import TelemetryBindings

func fixture(_ which: UInt32) throws(FlatBufferError) -> Fixture {
    guard let fixture = Fixture(rawValue: which) else { throw .indexOutOfRange }
    return fixture
}

@_cdecl("fb_swift_encode")
public func fbSwiftEncode(
    _ which: UInt32, _ storage: UnsafeMutablePointer<UInt8>, _ capacity: UInt32,
    _ count: UnsafeMutablePointer<UInt32>
) -> UInt32 {
    do throws(FlatBufferError) {
        var builder = try FlatBufferBuilder<25>(MutableSpan(_unsafeStart: storage, count: Int(capacity)))
        switch try fixture(which) {
        case .telemetry: try buildTelemetry(&builder)   // TelemetryProbe.swift
        case .telemetryMinimal: try buildMinimal(&builder)
        case let f where f == .sample || f == .samplePrefixed: try buildSample(&builder, f)
        case let f where f == .fieldsValues || f == .fieldsEmpty: try buildFields(&builder, f)
        case let f where f == .itemV1 || f == .itemV2: try buildItem(&builder, f)
        case let f where f == .collections || f == .collectionsPrefixed: try buildCollections(&builder, f)
        case let f where f == .envelopeV1 || f == .envelopeV2: try buildEnvelope(&builder, f)
        case let f: try buildScene(&builder, f)
        }
        count.pointee = UInt32(try builder.finishedBytes().count)
        return 0
    } catch {
        return UInt32(error.rawValue)
    }
}

@_cdecl("fb_swift_verify")
public func fbSwiftVerify(_ which: UInt32, _ bytes: UnsafePointer<UInt8>, _ count: UInt32) -> UInt32 {
    do throws(FlatBufferError) {
        _ = try fixture(which).verify(
            Span(_unsafeStart: bytes, count: Int(count)),
            limits: VerificationLimits(maxDepth: 8, maxObjects: 64, maxBytes: 4096))
        return 0
    } catch {
        return UInt32(error.rawValue)
    }
}

@_cdecl("fb_swift_check")
public func fbSwiftCheck(_ which: UInt32, _ bytes: UnsafePointer<UInt8>, _ count: UInt32) -> UInt32 {
    do throws(FlatBufferError) {
        let fixture = try fixture(which)
        let t = try BufferReader(Span(_unsafeStart: bytes, count: Int(count)))
            .root(framing: fixture.framing, identifier: fixture.identifier)
        switch fixture {
        case .telemetry: return try checkTelemetry(Frame(t))
        case .telemetryMinimal: return try checkMinimal(Frame(t))
        case .sample, .samplePrefixed: return try checkSample(t)
        case .fieldsValues: return try checkFieldsValues(t)
        case .fieldsEmpty: return try checkFieldsEmpty(t)
        case .itemV1: return try checkItemV1(t)
        case .itemV2: return try checkItemV2(t)
        case .collections, .collectionsPrefixed: return try checkCollections(t)
        case .envelopeV1: return try checkEnvelopeV1(t)
        case .envelopeV2: return try checkEnvelopeV2(t)
        case .unionVectorEmpty, .unionVectorMixed, .unionVectorAbsent: return try checkScene(t, fixture)
        }
    } catch {
        return UInt32(error.rawValue)
    }
}

func buildMinimal<let N: Int>(_ b: inout FlatBufferBuilder<N>) throws(FlatBufferError) {
    let reading = try Reading.create(builder: &b, sensor: 7)
    let device = try Device.create(builder: &b, name: try string(&b, ""))
    try Frame.start(&b)
    try Frame.addDevice(&b, device)
    try Frame.addEvent(&b, try EventChoice.reading(reading))
    let root = try Frame.end(&b)
    try Frame.finish(builder: &b, root: root)
}

// MARK: - Control values, written out independently of the builders

func equal(_ view: borrowing FBStringView, _ text: StaticString) throws(FlatBufferError) -> Bool {
    let bytes = try view.validatedUTF8()
    guard bytes.count == text.utf8CodeUnitCount else { return false }
    var i = 0
    while i < bytes.count {
        guard bytes[i] == text.utf8Start[i] else { return false }
        i &+= 1
    }
    return true
}

func equal(_ v: borrowing Vec3, _ x: Float32, _ y: Float32, _ z: Float32) throws(FlatBufferError) -> Bool {
    guard try v.x() == x, try v.y() == y, try v.z() == z else { return false }
    return true
}

/// One reading; `label` is nil when absent.
func equal(
    _ r: borrowing Reading, _ sensor: UInt32, _ value: Float64, _ label: StaticString?
) throws(FlatBufferError) -> Bool {
    guard try r.sensor() == sensor, try holds(r.table, 1, value) else { return false }
    guard let text = try r.label() else { return label == nil }
    guard let label else { return false }
    return try equal(text, label)
}

func checkTelemetry(_ f: borrowing Frame) throws(FlatBufferError) -> UInt32 {
    guard try f.b(), try f.i8() == -128, try f.u8() == 255 else { return 100 }
    guard try f.i16() == -32768, try f.u16() == 65535 else { return 101 }
    guard try f.i32() == -2_147_483_648, try f.u32() == 4_294_967_295 else { return 102 }
    guard try f.i64() == .min, try f.u64() == .max else { return 103 }
    guard try holds(f.table, 9, -0.0 as Float32), try holds(f.table, 10, 1.5 as Float64) else { return 104 }
    guard try f.mode() == .fault, try f.limit() == 0, try f.battery() == 0 else { return 105 }
    guard let stamp = try f.stamp(), try stamp.seconds() == 9_007_199_254_740_993,
          try stamp.nanos() == 999_999_999 else { return 106 }
    guard let position = try f.position(), try equal(position, 1, -2.5, 0.125) else { return 107 }
    guard let name = try f.name(), try equal(name, "probe-α") else { return 108 }
    guard let tags = try f.tags(), tags.count == 3, try equal(try tags.string(at: 0), ""),
          try equal(try tags.string(at: 1), "a\0b"), try equal(try tags.string(at: 2), "日本")
    else { return 109 }
    guard let samples = try f.samples(), samples.count == 3, try samples.element(at: 0) == -32768,
          try samples.element(at: 1) == 0, try samples.element(at: 2) == 32767 else { return 110 }
    guard let path = try f.path(), path.count == 2,
          try equal(Vec3(try path.structElement(at: 0)), 0, 0, 0),
          try equal(Vec3(try path.structElement(at: 1)), -1, 1, 3.5) else { return 111 }
    guard let readings = try f.readings(), readings.count == 3,
          try equal(Reading(try readings.table(at: 0)), 1, 20.5, "t"),
          try equal(Reading(try readings.table(at: 1)), 2, -0.0, nil),
          try equal(Reading(try readings.table(at: 2)), 3, 1e300, "") else { return 112 }
    let device = try f.device()
    guard try equal(try device.name(), "gw"), try device.serial() == 42 else { return 113 }
    guard let parent = try device.parent(), try equal(try parent.name(), "root"),
          try parent.serial() == 1 else { return 114 }
    if try parent.parent() != nil { return 115 }
    guard case .alarm(let alarm)? = try f.strictEvent(), try alarm.code() == 503,
          try equal(try alarm.message(), "overheat") else { return 116 }
    guard let calibration = try f.calibration(), try calibration.offset() == 0.5,
          try calibration.gain() == 1 else { return 117 }
    return 0
}

func checkMinimal(_ f: borrowing Frame) throws(FlatBufferError) -> UInt32 {
    guard try !f.b(), try f.i8() == 0, try f.u8() == 0, try f.i16() == 0, try f.u16() == 0,
          try f.i32() == 0, try f.u32() == 0, try f.i64() == 0, try f.u64() == 0,
          try f.f32() == 0, try f.f64() == 0 else { return 200 }
    guard try f.mode() == .active, try f.limit() == 100, try f.battery() == nil else { return 201 }
    if try f.stamp() != nil { return 202 }
    if try f.position() != nil { return 203 }
    if try f.name() != nil { return 204 }
    if try f.tags() != nil { return 205 }
    if try f.samples() != nil { return 206 }
    if try f.path() != nil { return 207 }
    if try f.readings() != nil { return 208 }
    if try f.calibration() != nil { return 209 }
    let device = try f.device()
    guard try equal(try device.name(), ""), try device.serial() == 0 else { return 210 }
    if try device.parent() != nil { return 211 }
    guard case .reading(let reading)? = try f.strictEvent(), try equal(reading, 7, 0, nil) else { return 212 }
    return 0
}
