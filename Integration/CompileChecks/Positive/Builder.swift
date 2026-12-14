// Positive compile checks for the stage-3 builder, written the way a
// generated binding will use it (RuntimeContract §1, TemperatureSensor).
// Compiled as a separate module for the host and for every embedded triple.

import FlatBuffersCore

/// Marker kind of `table TemperatureSensor`: no data, only a type.
public enum TemperatureSensorKind {}
/// Marker kind of another table, to show that offsets do not mix.
public enum ReadingKind {}

public enum TemperatureSensor {
    public static let fieldCount = 3
    public static let identifier = FileIdentifier(0x54, 0x45, 0x4D, 0x50) // "TEMP"

    public static func create<let N: Int>(
        builder: inout FlatBufferBuilder<N>,
        id: UInt32 = 0, temperature: Float32 = 0, timestamp: UInt64 = 0
    ) throws(FlatBufferError) -> Offset<TemperatureSensorKind> {
        try builder.startTable(fieldCount: fieldCount)
        try builder.add(slot: 2, value: timestamp, default: 0)
        try builder.add(slot: 0, value: id, default: 0)
        try builder.add(slot: 1, value: temperature, default: 0)
        return try builder.endTable(as: TemperatureSensorKind.self)
    }

    public static func finish<let N: Int>(
        builder: inout FlatBufferBuilder<N>,
        root: Offset<TemperatureSensorKind>, framing: Framing = .plain
    ) throws(FlatBufferError) {
        try builder.finish(root: root, framing: framing, identifier: identifier)
    }
}

/// A table with an optional scalar and a typed child reference.
public enum Reading {
    public static func create<let N: Int>(
        builder: inout FlatBufferBuilder<N>,
        sensor: Offset<TemperatureSensorKind>, delta: Int16?
    ) throws(FlatBufferError) -> Offset<ReadingKind> {
        try builder.startTable(fieldCount: 2)
        try builder.addOffset(slot: 0, target: sensor)
        try builder.addOptional(slot: 1, value: delta)
        return try builder.endTable(as: ReadingKind.self)
    }
}

/// The contract example end to end: caller-owned storage, build, finish,
/// read back through the borrowed result. Returns the temperature bits or
/// `0x8000_0000 | code`.
public func buildAndReadSensor() -> UInt32 {
    var storage = InlineArray<128, UInt8>(repeating: 0)
    do throws(FlatBufferError) {
        var builder = try FlatBufferBuilder<3>(storage.mutableSpan)
        let offset = try TemperatureSensor.create(
            builder: &builder, id: 1, temperature: 24.5, timestamp: 123456
        )
        try TemperatureSensor.finish(builder: &builder, root: offset)
        let bytes = try builder.finishedBytes()
        let root = try BufferReader(bytes).root(identifier: TemperatureSensor.identifier)
        let value = try root.float32(slot: 1)
        return value.bitPattern
    } catch {
        return 0x8000_0000 | UInt32(error.rawValue)
    }
}

/// A finished message is read through a reader whose lifetime is copied from
/// the builder's borrowed bytes. `reset` is allowed once that borrow ends.
/// Swift 6.4.3 keeps a local `let` of a borrowed view alive until the end
/// of its lexical scope, so the views live in a nested `do` block.
public func buildTwice() -> UInt8 {
    var storage = InlineArray<64, UInt8>(repeating: 0)
    do throws(FlatBufferError) {
        var builder = try FlatBufferBuilder<3>(storage.mutableSpan)
        _ = try TemperatureSensor.create(builder: &builder, id: 7)
        builder.abandon()
        builder.reset()

        let first = try TemperatureSensor.create(builder: &builder, id: 7)
        let reading = try Reading.create(builder: &builder, sensor: first, delta: 0)
        try builder.finish(root: reading, framing: .sizePrefixed)
        let present: Bool
        do {
            let bytes = try builder.finishedBytes()
            let root = try BufferReader(bytes).root(framing: .sizePrefixed)
            present = try root.optionalInt16(slot: 1) != nil
        }
        builder.reset()
        return present ? 1 : 0
    } catch {
        return error.rawValue
    }
}
