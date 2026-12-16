// Google's side: the same message, the same fields in the same order, through
// the code flatc generates (Telemetry_generated.swift). That code is compiled
// into this module, which is the fastest arrangement for it.

import FlatBuffers

enum Google {
    typealias Vec3 = Telemetry_Vec3

    /// `b` is reused and keeps its capacity, so it does not allocate its
    /// buffer again.
    @inline(never)
    static func build(_ b: inout FlatBufferBuilder) -> Int {
        b.clear(keepingCapacity: true)
        let rootName = b.create(string: "root")
        let parent = Telemetry_Device.createDevice(&b, nameOffset: rootName, serial: 1)
        let gateway = b.create(string: "gw")
        let device = Telemetry_Device.createDevice(&b, nameOffset: gateway, serial: 42, parentOffset: parent)
        let text = b.create(string: "overheat")
        let alarm = Telemetry_Alarm.createAlarm(&b, code: 503, messageOffset: text)
        let label = b.create(string: "t")
        let first = Telemetry_Reading.createReading(&b, sensor: 1, value: 20.5, labelOffset: label)
        let second = Telemetry_Reading.createReading(&b, sensor: 2, value: -0.0)
        let empty = b.create(string: "")
        let third = Telemetry_Reading.createReading(&b, sensor: 3, value: 1e300, labelOffset: empty)
        let readings = b.createVector(ofOffsets: [first, second, third])
        let path = b.createVector(ofStructs: [Vec3(x: 0, y: 0, z: 0), Vec3(x: -1, y: 1, z: 3.5)])
        let samples = b.createVector([Int16.min, 0, .max])
        let tag0 = b.create(string: "")
        let tag1 = b.create(string: "a\0b")
        let tag2 = b.create(string: "日本")
        let tags = b.createVector(ofOffsets: [tag0, tag1, tag2])
        let name = b.create(string: "probe-α")
        let calibration = Telemetry_Calibration.createCalibration(&b, offset: 0.5)
        let root = Telemetry_Frame.createFrame(
            &b, b: true, i8: .min, u8: .max, i16: .min, u16: .max, i32: .min, u32: .max, i64: .min, u64: .max,
            f32: -0.0, f64: 1.5, mode: .fault, limit: 0, battery: 0,
            stamp: Telemetry_Stamp(seconds: 9_007_199_254_740_993, nanos: 999_999_999),
            position: Vec3(x: 1, y: -2.5, z: 0.125), nameOffset: name, tagsVectorOffset: tags,
            samplesVectorOffset: samples, pathVectorOffset: path, readingsVectorOffset: readings,
            deviceOffset: device, eventType: .alarm, eventOffset: alarm, calibrationOffset: calibration)
        Telemetry_Frame.finish(&b, end: root)
        return Int(b.size)
    }

    /// Returns the `u8` field.
    @inline(never)
    static func verify(_ buffer: inout ByteBuffer) throws -> Int {
        let frame: Telemetry_Frame = try getCheckedRoot(byteBuffer: &buffer, fileId: "TLMY")
        return Int(frame.u8)
    }

    /// The checksum of `Embedded.read`.
    @inline(never)
    static func read(_ buffer: inout ByteBuffer) -> Int {
        let f: Telemetry_Frame = getRoot(byteBuffer: &buffer)
        var h: UInt32 = 2_166_136_261
        fold(f.b ? 1 : 0 as UInt32, &h)
        fold(UInt32(truncatingIfNeeded: f.i8), &h)
        fold(UInt32(f.u8), &h)
        fold(UInt32(truncatingIfNeeded: f.i16), &h)
        fold(UInt32(f.u16), &h)
        fold(UInt32(bitPattern: f.i32), &h)
        fold(f.u32, &h)
        fold(UInt64(bitPattern: f.i64), &h)
        fold(f.u64, &h)
        fold(f.f32.bitPattern, &h)
        fold(f.f64.bitPattern, &h)
        fold(UInt32(f.mode.rawValue), &h)
        fold(UInt32(bitPattern: f.limit), &h)
        if let battery = f.battery { fold(UInt32(battery), &h) }
        if let stamp = f.stamp { fold(stamp.seconds, &h); fold(stamp.nanos, &h) }
        if let position = f.position { fold(position, &h) }
        if let name = f.name { fold(name, &h) }
        fold(UInt32(f.tagsCount), &h)
        for i in 0 ..< f.tagsCount { fold(f.tags(at: i)!, &h) }
        fold(UInt32(f.samplesCount), &h)
        for i in 0 ..< f.samplesCount { fold(UInt32(truncatingIfNeeded: f.samples(at: i)), &h) }
        fold(UInt32(f.pathCount), &h)
        for i in 0 ..< f.pathCount { fold(f.path(at: i)!, &h) }
        fold(UInt32(f.readingsCount), &h)
        for i in 0 ..< f.readingsCount { fold(f.readings(at: i)!, &h) }
        var device = f.device!
        while true {
            fold(device.name, &h)
            fold(device.serial, &h)
            guard let parent = device.parent else { break }
            device = parent
        }
        if f.eventType == .alarm, let alarm = f.event(type: Telemetry_Alarm.self) {
            fold(UInt32(alarm.code), &h)
            fold(alarm.message, &h)
        }
        if let calibration = f.calibration {
            fold(calibration.offset.bitPattern, &h)
            fold(calibration.gain.bitPattern, &h)
        }
        return Int(h)
    }

    @inline(__always)
    private static func fold(_ v: UInt32, _ h: inout UInt32) { h = (h ^ v) &* 16_777_619 }

    @inline(__always)
    private static func fold(_ v: UInt64, _ h: inout UInt32) {
        fold(UInt32(truncatingIfNeeded: v), &h)
        fold(UInt32(truncatingIfNeeded: v >> 32), &h)
    }

    private static func fold(_ s: String, _ h: inout UInt32) {
        fold(UInt32(s.utf8.count), &h)
        for c in s.utf8 { fold(UInt32(c), &h) }
    }

    private static func fold(_ v: Vec3, _ h: inout UInt32) {
        fold(v.x.bitPattern, &h)
        fold(v.y.bitPattern, &h)
        fold(v.z.bitPattern, &h)
    }

    private static func fold(_ r: Telemetry_Reading, _ h: inout UInt32) {
        fold(r.sensor, &h)
        fold(r.value.bitPattern, &h)
        if let label = r.label { fold(label, &h) }
    }
}
