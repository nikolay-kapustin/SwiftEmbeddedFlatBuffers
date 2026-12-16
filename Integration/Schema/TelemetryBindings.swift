// Hand-written bindings for Telemetry.fbs in the shape the generator is
// expected to emit (RuntimeContract §3): public core API only, no
// Foundation, String, Array, classes, existentials or capturing closures.
// Built as the separate module `TelemetryBindings` (tests), into the probe
// images (Embedded) and checked by the stage 5 tests and interop.

import FlatBuffersCore

/// File identifier "TLMY".
public let telemetryIdentifier = FileIdentifier(0x54, 0x4C, 0x4D, 0x59)

// MARK: - Kinds (markers for Offset<K>)

public enum FrameKind: TableKind {}
public enum ReadingKind: TableKind {}
public enum AlarmKind: TableKind {}
public enum CalibrationKind: TableKind {}
public enum DeviceKind: TableKind {}
public enum Vec3Kind {}
public enum EventUnion {}

// MARK: - Enum Mode : ubyte

/// `enum Mode : ubyte`. Unknown values of newer schemas are kept raw.
public struct Mode: RawRepresentable, Equatable, Sendable, BitwiseCopyable {
    public var rawValue: UInt8
    @inlinable public init(rawValue: UInt8) { self.rawValue = rawValue }
    public static let idle = Mode(rawValue: 0)
    public static let active = Mode(rawValue: 1)
    public static let fault = Mode(rawValue: 2)
}

// MARK: - Structs

/// `struct Vec3 { x:float; y:float; z:float; }`, size 12, alignment 4.
public struct Vec3: ~Escapable {
    public static let size = 12
    public static let alignment = 4
    public let view: StructView

    @inlinable
    @_lifetime(copy view)
    public init(_ view: StructView) { self.view = view }

    @inlinable
    public func x() throws(FlatBufferError) -> Float32 { try view.scalar(Float32.self, at: 0) }
    @inlinable
    public func y() throws(FlatBufferError) -> Float32 { try view.scalar(Float32.self, at: 4) }
    @inlinable
    public func z() throws(FlatBufferError) -> Float32 { try view.scalar(Float32.self, at: 8) }

    @inlinable
    public static func write(
        into buffer: inout StructBuffer<12>, x: Float32, y: Float32, z: Float32
    ) throws(FlatBufferError) {
        buffer.clear()
        try buffer.store(x, at: 0)
        try buffer.store(y, at: 4)
        try buffer.store(z, at: 8)
    }
}

/// `struct Stamp { seconds:ulong; nanos:uint; }`, size 16, alignment 8.
public struct Stamp: ~Escapable {
    public static let size = 16
    public static let alignment = 8
    public let view: StructView

    @inlinable
    @_lifetime(copy view)
    public init(_ view: StructView) { self.view = view }

    @inlinable
    public func seconds() throws(FlatBufferError) -> UInt64 { try view.scalar(UInt64.self, at: 0) }
    @inlinable
    public func nanos() throws(FlatBufferError) -> UInt32 { try view.scalar(UInt32.self, at: 8) }

    @inlinable
    public static func write(
        into buffer: inout StructBuffer<16>, seconds: UInt64, nanos: UInt32
    ) throws(FlatBufferError) {
        buffer.clear()  // bytes 12..<16 are padding and stay zero
        try buffer.store(seconds, at: 0)
        try buffer.store(nanos, at: 8)
    }
}

// MARK: - Table Reading

/// `table Reading { sensor:uint; value:double; label:string; }`
public struct Reading: ~Escapable {
    public static let fieldCount = 3
    public let table: TableReader

    @inlinable
    @_lifetime(copy table)
    public init(_ table: TableReader) { self.table = table }

    @inlinable
    public func sensor() throws(FlatBufferError) -> UInt32 { try table.uint32(slot: 0) }
    @inlinable
    public func value() throws(FlatBufferError) -> Float64 { try table.float64(slot: 1) }
    @inlinable
    @_lifetime(copy self)
    public func label() throws(FlatBufferError) -> FBStringView? { try table.string(slot: 2) }

    @inlinable
    public static func create<let N: Int>(
        builder: inout FlatBufferBuilder<N>, sensor: UInt32 = 0, value: Float64 = 0,
        label: Offset<StringRef>? = nil
    ) throws(FlatBufferError) -> Offset<ReadingKind> {
        try builder.startTable(fieldCount: fieldCount)
        try builder.add(slot: 1, value: value, default: 0)
        if let label { try builder.addOffset(slot: 2, target: label) }
        try builder.add(slot: 0, value: sensor, default: 0)
        return try builder.endTable(as: ReadingKind.self)
    }
}

// MARK: - Table Alarm

/// `table Alarm { code:ushort; message:string (required); }`
public struct Alarm: ~Escapable {
    public static let fieldCount = 2
    public let table: TableReader

    @inlinable
    @_lifetime(copy table)
    public init(_ table: TableReader) { self.table = table }

    @inlinable
    public func code() throws(FlatBufferError) -> UInt16 { try table.uint16(slot: 0) }
    @inlinable
    @_lifetime(copy self)
    public func message() throws(FlatBufferError) -> FBStringView { try table.requiredString(slot: 1) }

    @inlinable
    public static func create<let N: Int>(
        builder: inout FlatBufferBuilder<N>, code: UInt16 = 0, message: Offset<StringRef>
    ) throws(FlatBufferError) -> Offset<AlarmKind> {
        try builder.startTable(fieldCount: fieldCount)
        try builder.addOffset(slot: 1, target: message)
        try builder.add(slot: 0, value: code, default: 0)
        return try builder.endTable(as: AlarmKind.self)
    }
}

// MARK: - Table Calibration

/// `table Calibration { offset:float = 0; gain:float = 1; }`
public struct Calibration: ~Escapable {
    public static let fieldCount = 2
    public let table: TableReader

    @inlinable
    @_lifetime(copy table)
    public init(_ table: TableReader) { self.table = table }

    @inlinable
    public func offset() throws(FlatBufferError) -> Float32 { try table.float32(slot: 0, default: 0) }
    @inlinable
    public func gain() throws(FlatBufferError) -> Float32 { try table.float32(slot: 1, default: 1) }

    @inlinable
    public static func create<let N: Int>(
        builder: inout FlatBufferBuilder<N>, offset: Float32 = 0, gain: Float32 = 1
    ) throws(FlatBufferError) -> Offset<CalibrationKind> {
        try builder.startTable(fieldCount: fieldCount)
        try builder.add(slot: 0, value: offset, default: 0)
        try builder.add(slot: 1, value: gain, default: 1)
        return try builder.endTable(as: CalibrationKind.self)
    }
}

// MARK: - Table Device

/// `table Device { name:string (required); serial:ulong; parent:Device; }`
public struct Device: ~Escapable {
    public static let fieldCount = 3
    public let table: TableReader

    @inlinable
    @_lifetime(copy table)
    public init(_ table: TableReader) { self.table = table }

    @inlinable
    @_lifetime(copy self)
    public func name() throws(FlatBufferError) -> FBStringView { try table.requiredString(slot: 0) }
    @inlinable
    public func serial() throws(FlatBufferError) -> UInt64 { try table.uint64(slot: 1) }
    @inlinable
    @_lifetime(copy self)
    public func parent() throws(FlatBufferError) -> Device? {
        guard let child = try table.table(slot: 2) else { return nil }
        return Device(child)
    }

    @inlinable
    public static func create<let N: Int>(
        builder: inout FlatBufferBuilder<N>, name: Offset<StringRef>, serial: UInt64 = 0,
        parent: Offset<DeviceKind>? = nil
    ) throws(FlatBufferError) -> Offset<DeviceKind> {
        try builder.startTable(fieldCount: fieldCount)
        try builder.add(slot: 1, value: serial, default: 0)
        try builder.addOffset(slot: 0, target: name)
        if let parent { try builder.addOffset(slot: 2, target: parent) }
        return try builder.endTable(as: DeviceKind.self)
    }
}

// MARK: - Union Event

/// The tag of `union Event { Reading, Alarm }`; unknown tags are kept raw.
public struct EventType: RawRepresentable, Equatable, Sendable, BitwiseCopyable {
    public var rawValue: UInt8
    @inlinable public init(rawValue: UInt8) { self.rawValue = rawValue }
    public static let none = EventType(rawValue: 0)
    public static let reading = EventType(rawValue: 1)
    public static let alarm = EventType(rawValue: 2)
}

/// A present `Event` value.
public enum EventValue: ~Escapable {
    case reading(Reading)
    case alarm(Alarm)
    /// A tag this schema does not know: the target is not interpreted.
    case unknown(UInt8)
}

/// Choices for writing an `Event`: a tag paired with its table kind.
public enum EventChoice {
    @inlinable
    public static func reading(_ target: Offset<ReadingKind>) throws(FlatBufferError) -> UnionOffset<EventUnion> {
        try UnionOffset(tag: EventType.reading.rawValue, target: target)
    }
    @inlinable
    public static func alarm(_ target: Offset<AlarmKind>) throws(FlatBufferError) -> UnionOffset<EventUnion> {
        try UnionOffset(tag: EventType.alarm.rawValue, target: target)
    }
}

@inlinable
@_lifetime(copy value)
func eventValue(_ value: UnionReader, strict: Bool) throws(FlatBufferError) -> EventValue {
    switch value.tag {
    case EventType.reading.rawValue: return .reading(Reading(try value.table()))
    case EventType.alarm.rawValue: return .alarm(Alarm(try value.table()))
    default:
        if strict { throw .unknownUnionTag }
        return .unknown(value.tag)
    }
}

// MARK: - Root table Frame

/// `table Frame`, the root type (`file_identifier "TLMY"`).
public struct Frame: ~Escapable {
    /// Physical slots, the two union slots included.
    public static let fieldCount = 25
    /// Largest slot count of any table reachable from the root: the `N`
    /// of a builder for a whole message.
    public static let maxFieldCount = 25
    public let table: TableReader

    @inlinable
    @_lifetime(copy table)
    public init(_ table: TableReader) { self.table = table }

    /// Checks the frame, the identifier and the root table only. Use
    /// `verify` before trusting the whole message.
    @inlinable
    @_lifetime(copy bytes)
    public static func root(
        from bytes: Span<UInt8>, framing: Framing = .plain
    ) throws(FlatBufferError) -> Frame {
        Frame(try BufferReader(bytes).root(framing: framing, identifier: telemetryIdentifier))
    }

    /// Full verification of every known field (stack of 8 frames).
    @inlinable
    public static func verify(
        _ bytes: Span<UInt8>, framing: Framing = .plain, limits: VerificationLimits
    ) throws(FlatBufferError) -> VerificationSummary {
        try FlatBufferVerifier<TelemetrySchema, 8>.verifyRoot(
            bytes, rootType: TelemetrySchema.frame, framing: framing,
            identifier: telemetryIdentifier, limits: limits)
    }

    @inlinable
    public func b() throws(FlatBufferError) -> Bool { try table.bool(slot: 0) }
    @inlinable
    public func i8() throws(FlatBufferError) -> Int8 { try table.int8(slot: 1) }
    @inlinable
    public func u8() throws(FlatBufferError) -> UInt8 { try table.uint8(slot: 2) }
    @inlinable
    public func i16() throws(FlatBufferError) -> Int16 { try table.int16(slot: 3) }
    @inlinable
    public func u16() throws(FlatBufferError) -> UInt16 { try table.uint16(slot: 4) }
    @inlinable
    public func i32() throws(FlatBufferError) -> Int32 { try table.int32(slot: 5) }
    @inlinable
    public func u32() throws(FlatBufferError) -> UInt32 { try table.uint32(slot: 6) }
    @inlinable
    public func i64() throws(FlatBufferError) -> Int64 { try table.int64(slot: 7) }
    @inlinable
    public func u64() throws(FlatBufferError) -> UInt64 { try table.uint64(slot: 8) }
    @inlinable
    public func f32() throws(FlatBufferError) -> Float32 { try table.float32(slot: 9) }
    @inlinable
    public func f64() throws(FlatBufferError) -> Float64 { try table.float64(slot: 10) }
    @inlinable
    public func mode() throws(FlatBufferError) -> Mode {
        Mode(rawValue: try table.uint8(slot: 11, default: Mode.active.rawValue))
    }
    @inlinable
    public func limit() throws(FlatBufferError) -> Int32 { try table.int32(slot: 12, default: 100) }
    @inlinable
    public func battery() throws(FlatBufferError) -> UInt8? { try table.optionalUInt8(slot: 13) }

    @inlinable
    @_lifetime(copy self)
    public func stamp() throws(FlatBufferError) -> Stamp? {
        guard let view = try table.structField(slot: 14, size: Stamp.size, alignment: Stamp.alignment)
        else { return nil }
        return Stamp(view)
    }
    @inlinable
    @_lifetime(copy self)
    public func position() throws(FlatBufferError) -> Vec3? {
        guard let view = try table.structField(slot: 15, size: Vec3.size, alignment: Vec3.alignment)
        else { return nil }
        return Vec3(view)
    }
    @inlinable
    @_lifetime(copy self)
    public func name() throws(FlatBufferError) -> FBStringView? { try table.string(slot: 16) }
    @inlinable
    @_lifetime(copy self)
    public func tags() throws(FlatBufferError) -> VectorReader<StringRef>? { try table.stringVector(slot: 17) }
    @inlinable
    @_lifetime(copy self)
    public func samples() throws(FlatBufferError) -> VectorReader<Int16>? {
        try table.vector(of: Int16.self, slot: 18)
    }
    @inlinable
    @_lifetime(copy self)
    public func path() throws(FlatBufferError) -> VectorReader<StructRef<Vec3Kind>>? {
        try table.structVector(of: Vec3Kind.self, slot: 19, size: Vec3.size, alignment: Vec3.alignment)
    }
    @inlinable
    @_lifetime(copy self)
    public func readings() throws(FlatBufferError) -> VectorReader<TableRef<ReadingKind>>? {
        try table.tableVector(of: ReadingKind.self, slot: 20)
    }
    @inlinable
    @_lifetime(copy self)
    public func device() throws(FlatBufferError) -> Device { Device(try table.requiredTable(slot: 21)) }

    @inlinable
    public func eventType() throws(FlatBufferError) -> EventType {
        EventType(rawValue: try table.uint8(slot: 22))
    }
    /// The event, `nil` for NONE; an unknown tag is `.unknown(tag)`.
    @inlinable
    @_lifetime(copy self)
    public func event() throws(FlatBufferError) -> EventValue? {
        guard let value = try table.union(typeSlot: 22, valueSlot: 23) else { return nil }
        return try eventValue(value, strict: false)
    }
    /// Like `event`, but an unknown tag is `unknownUnionTag`.
    @inlinable
    @_lifetime(copy self)
    public func strictEvent() throws(FlatBufferError) -> EventValue? {
        guard let value = try table.union(typeSlot: 22, valueSlot: 23) else { return nil }
        return try eventValue(value, strict: true)
    }
    @inlinable
    @_lifetime(copy self)
    public func calibration() throws(FlatBufferError) -> Calibration? {
        guard let child = try table.table(slot: 24) else { return nil }
        return Calibration(child)
    }

    // Staged writing: `start`, any `add…`, then `end`, which checks the
    // required `device`. Children must be finished before `start`.

    @inlinable
    public static func start<let N: Int>(_ builder: inout FlatBufferBuilder<N>) throws(FlatBufferError) {
        try builder.startTable(fieldCount: fieldCount)
    }
    @inlinable
    public static func addB<let N: Int>(_ b: inout FlatBufferBuilder<N>, _ v: Bool) throws(FlatBufferError) {
        try b.add(slot: 0, value: v, default: false)
    }
    @inlinable
    public static func addI8<let N: Int>(_ b: inout FlatBufferBuilder<N>, _ v: Int8) throws(FlatBufferError) {
        try b.add(slot: 1, value: v, default: 0)
    }
    @inlinable
    public static func addU8<let N: Int>(_ b: inout FlatBufferBuilder<N>, _ v: UInt8) throws(FlatBufferError) {
        try b.add(slot: 2, value: v, default: 0)
    }
    @inlinable
    public static func addI16<let N: Int>(_ b: inout FlatBufferBuilder<N>, _ v: Int16) throws(FlatBufferError) {
        try b.add(slot: 3, value: v, default: 0)
    }
    @inlinable
    public static func addU16<let N: Int>(_ b: inout FlatBufferBuilder<N>, _ v: UInt16) throws(FlatBufferError) {
        try b.add(slot: 4, value: v, default: 0)
    }
    @inlinable
    public static func addI32<let N: Int>(_ b: inout FlatBufferBuilder<N>, _ v: Int32) throws(FlatBufferError) {
        try b.add(slot: 5, value: v, default: 0)
    }
    @inlinable
    public static func addU32<let N: Int>(_ b: inout FlatBufferBuilder<N>, _ v: UInt32) throws(FlatBufferError) {
        try b.add(slot: 6, value: v, default: 0)
    }
    @inlinable
    public static func addI64<let N: Int>(_ b: inout FlatBufferBuilder<N>, _ v: Int64) throws(FlatBufferError) {
        try b.add(slot: 7, value: v, default: 0)
    }
    @inlinable
    public static func addU64<let N: Int>(_ b: inout FlatBufferBuilder<N>, _ v: UInt64) throws(FlatBufferError) {
        try b.add(slot: 8, value: v, default: 0)
    }
    @inlinable
    public static func addF32<let N: Int>(_ b: inout FlatBufferBuilder<N>, _ v: Float32) throws(FlatBufferError) {
        try b.add(slot: 9, value: v, default: 0)
    }
    @inlinable
    public static func addF64<let N: Int>(_ b: inout FlatBufferBuilder<N>, _ v: Float64) throws(FlatBufferError) {
        try b.add(slot: 10, value: v, default: 0)
    }
    @inlinable
    public static func addMode<let N: Int>(_ b: inout FlatBufferBuilder<N>, _ v: Mode) throws(FlatBufferError) {
        try b.add(slot: 11, value: v.rawValue, default: Mode.active.rawValue)
    }
    @inlinable
    public static func addLimit<let N: Int>(_ b: inout FlatBufferBuilder<N>, _ v: Int32) throws(FlatBufferError) {
        try b.add(slot: 12, value: v, default: 100)
    }
    @inlinable
    public static func addBattery<let N: Int>(_ b: inout FlatBufferBuilder<N>, _ v: UInt8?) throws(FlatBufferError) {
        try b.addOptional(slot: 13, value: v)
    }
    @inlinable
    public static func addStamp<let N: Int>(
        _ b: inout FlatBufferBuilder<N>, _ v: inout StructBuffer<16>
    ) throws(FlatBufferError) {
        try b.addStruct(slot: 14, buffer: &v, alignment: Stamp.alignment)
    }
    @inlinable
    public static func addPosition<let N: Int>(
        _ b: inout FlatBufferBuilder<N>, _ v: inout StructBuffer<12>
    ) throws(FlatBufferError) {
        try b.addStruct(slot: 15, buffer: &v, alignment: Vec3.alignment)
    }
    @inlinable
    public static func addName<let N: Int>(_ b: inout FlatBufferBuilder<N>, _ v: Offset<StringRef>) throws(FlatBufferError) {
        try b.addOffset(slot: 16, target: v)
    }
    @inlinable
    public static func addTags<let N: Int>(
        _ b: inout FlatBufferBuilder<N>, _ v: Offset<VectorRef<StringRef>>
    ) throws(FlatBufferError) {
        try b.addOffset(slot: 17, target: v)
    }
    @inlinable
    public static func addSamples<let N: Int>(
        _ b: inout FlatBufferBuilder<N>, _ v: Offset<VectorRef<Int16>>
    ) throws(FlatBufferError) {
        try b.addOffset(slot: 18, target: v)
    }
    @inlinable
    public static func addPath<let N: Int>(
        _ b: inout FlatBufferBuilder<N>, _ v: Offset<VectorRef<StructRef<Vec3Kind>>>
    ) throws(FlatBufferError) {
        try b.addOffset(slot: 19, target: v)
    }
    @inlinable
    public static func addReadings<let N: Int>(
        _ b: inout FlatBufferBuilder<N>, _ v: Offset<VectorRef<TableRef<ReadingKind>>>
    ) throws(FlatBufferError) {
        try b.addOffset(slot: 20, target: v)
    }
    @inlinable
    public static func addDevice<let N: Int>(_ b: inout FlatBufferBuilder<N>, _ v: Offset<DeviceKind>) throws(FlatBufferError) {
        try b.addOffset(slot: 21, target: v)
    }
    @inlinable
    public static func addEvent<let N: Int>(
        _ b: inout FlatBufferBuilder<N>, _ v: UnionOffset<EventUnion>?
    ) throws(FlatBufferError) {
        try b.addUnion(typeSlot: 22, valueSlot: 23, value: v)
    }
    @inlinable
    public static func addCalibration<let N: Int>(
        _ b: inout FlatBufferBuilder<N>, _ v: Offset<CalibrationKind>
    ) throws(FlatBufferError) {
        try b.addOffset(slot: 24, target: v)
    }

    /// Closes the table. A missing required `device` is
    /// `missingRequiredField`; any error leaves the builder failed.
    @inlinable
    public static func end<let N: Int>(_ builder: inout FlatBufferBuilder<N>) throws(FlatBufferError) -> Offset<FrameKind> {
        do throws(FlatBufferError) {
            guard try builder.hasField(21) else { throw .missingRequiredField }
            return try builder.endTable(as: FrameKind.self)
        } catch {
            builder.abandon()
            throw error
        }
    }

    @inlinable
    public static func finish<let N: Int>(
        builder: inout FlatBufferBuilder<N>, root: Offset<FrameKind>, framing: Framing = .plain
    ) throws(FlatBufferError) {
        try builder.finish(root: root, framing: framing, identifier: telemetryIdentifier)
    }
}

// MARK: - Verification schema

/// Telemetry.fbs for `FlatBufferVerifier`: table type and union IDs, and
/// the known fields of every table in slot order.
public enum TelemetrySchema: VerificationSchema {
    public static let frame = 0
    public static let reading = 1
    public static let alarm = 2
    public static let calibration = 3
    public static let device = 4
    public static let event = 0

    @inlinable
    public static func field(of type: Int, at index: Int) -> FieldRule? {
        switch type {
        case frame:
            switch index {
            case 0: return .scalar(slot: 0, width: 1)
            case 1: return .scalar(slot: 1, width: 1)
            case 2: return .scalar(slot: 2, width: 1)
            case 3: return .scalar(slot: 3, width: 2)
            case 4: return .scalar(slot: 4, width: 2)
            case 5: return .scalar(slot: 5, width: 4)
            case 6: return .scalar(slot: 6, width: 4)
            case 7: return .scalar(slot: 7, width: 8)
            case 8: return .scalar(slot: 8, width: 8)
            case 9: return .scalar(slot: 9, width: 4)
            case 10: return .scalar(slot: 10, width: 8)
            case 11: return .scalar(slot: 11, width: 1)
            case 12: return .scalar(slot: 12, width: 4)
            case 13: return .scalar(slot: 13, width: 1)
            case 14: return .structure(slot: 14, size: Stamp.size, alignment: Stamp.alignment)
            case 15: return .structure(slot: 15, size: Vec3.size, alignment: Vec3.alignment)
            case 16: return .string(slot: 16)
            case 17: return .stringVector(slot: 17)
            case 18: return .scalarVector(slot: 18, width: 2)
            case 19: return .structVector(slot: 19, size: Vec3.size, alignment: Vec3.alignment)
            case 20: return .tableVector(slot: 20, type: reading)
            case 21: return .table(slot: 21, type: device, required: true)
            case 22: return .union(typeSlot: 22, valueSlot: 23, union: event)
            case 23: return .table(slot: 24, type: calibration)
            default: return nil
            }
        case reading:
            switch index {
            case 0: return .scalar(slot: 0, width: 4)
            case 1: return .scalar(slot: 1, width: 8)
            case 2: return .string(slot: 2)
            default: return nil
            }
        case alarm:
            switch index {
            case 0: return .scalar(slot: 0, width: 2)
            case 1: return .string(slot: 1, required: true)
            default: return nil
            }
        case calibration:
            switch index {
            case 0: return .scalar(slot: 0, width: 4)
            case 1: return .scalar(slot: 1, width: 4)
            default: return nil
            }
        case device:
            switch index {
            case 0: return .string(slot: 0, required: true)
            case 1: return .scalar(slot: 1, width: 8)
            case 2: return .table(slot: 2, type: device)
            default: return nil
            }
        default:
            return nil
        }
    }

    @inlinable
    public static func unionMember(of union: Int, tag: UInt8) -> Int? {
        guard union == event else { return nil }
        switch tag {
        case EventType.reading.rawValue: return reading
        case EventType.alarm.rawValue: return alarm
        default: return nil
        }
    }
}
