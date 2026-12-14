// Positive compile checks for stage 4: strings, vectors and inline structs
// through the public API, in the style of a generated binding. Compiled as
// a separate module for the host and every embedded triple.

import FlatBuffersCore

public enum PointKind {}
public enum ShapeKind {}

/// `struct Point { x:int; y:int; tag:ubyte; }`: x 0, y 4, tag 8, size 12, align 4.
public struct Point {
    public static let size = 12, alignment = 4

    public static func write(
        into buffer: inout StructBuffer<12>, x: Int32, y: Int32, tag: UInt8
    ) throws(FlatBufferError) {
        buffer.clear()
        try buffer.store(x, at: 0)
        try buffer.store(y, at: 4)
        try buffer.store(tag, at: 8)
    }
}

/// `table Shape { name:string; origin:Point; path:[Point]; weights:[float]; labels:[string]; }`
public enum Shape {
    public static let fieldCount = 5

    public static func create<let N: Int>(
        builder: inout FlatBufferBuilder<N>, name: Span<UInt8>,
        origin: inout StructBuffer<12>, path: Offset<VectorRef<StructRef<PointKind>>>,
        weights: Offset<VectorRef<Float32>>, labels: Offset<VectorRef<StringRef>>
    ) throws(FlatBufferError) -> Offset<ShapeKind> {
        let nameOffset = try builder.createString(name)
        try builder.startTable(fieldCount: fieldCount)
        try builder.addOffset(slot: 0, target: nameOffset)
        try builder.addStruct(slot: 1, buffer: &origin, alignment: Point.alignment)
        try builder.addOffset(slot: 2, target: path)
        try builder.addOffset(slot: 3, target: weights)
        try builder.addOffset(slot: 4, target: labels)
        return try builder.endTable(as: ShapeKind.self)
    }
}

/// Builds a Shape with a 3-point path written through one reused buffer,
/// reads every part back and returns a checksum, or `0x8000_0000 | code`.
public func buildAndReadShape() -> UInt32 {
    var storage = InlineArray<256, UInt8>(repeating: 0)
    var name = InlineArray<5, UInt8>(repeating: 0x61)   // "aaaaa"
    name[4] = 0x7A                                       // "aaaaz"
    var weights = InlineArray<3, Float32>(repeating: 0.5)
    weights[2] = -0.0
    do throws(FlatBufferError) {
        var builder = try FlatBufferBuilder<5>(storage.mutableSpan)
        var point = try StructBuffer<12>()
        try builder.startStructVector(count: 3, size: Point.size, alignment: Point.alignment)
        var i: Int32 = 3
        while i > 0 {                                    // last element first
            i &-= 1
            try Point.write(into: &point, x: i, y: -i, tag: UInt8(truncatingIfNeeded: i))
            try builder.appendStruct(&point)
        }
        let path = try builder.endStructVector(as: PointKind.self)
        let weightVector = try builder.createVector(weights.span)
        let first = try builder.createString(name.span)
        let labels = try builder.createStringVector(InlineArray<2, Offset<StringRef>>(repeating: first).span)
        try Point.write(into: &point, x: 7, y: 8, tag: 9)
        let shape = try Shape.create(
            builder: &builder, name: name.span, origin: &point, path: path,
            weights: weightVector, labels: labels)
        try builder.finish(root: shape)

        let bytes = try builder.finishedBytes()
        let root = try BufferReader(bytes).root()
        var sum: UInt32 = 0
        guard let text = try root.string(slot: 0),
              let origin = try root.structField(slot: 1, size: Point.size, alignment: Point.alignment),
              let pathView = try root.structVector(of: PointKind.self, slot: 2, size: 12, alignment: 4),
              let weightView = try root.vector(of: Float32.self, slot: 3),
              let labelView = try root.stringVector(slot: 4)
        else { return 0x8000_0000 | UInt32(FlatBufferError.missingRequiredField.rawValue) }
        let valid = try text.validatedUTF8()
        sum &+= UInt32(truncatingIfNeeded: valid.count)
        sum &+= UInt32(bitPattern: try origin.scalar(Int32.self, at: 4))
        var k = 0
        while k < pathView.count {
            sum &+= UInt32(try pathView.structElement(at: k).scalar(UInt8.self, at: 8))
            k &+= 1
        }
        sum &+= try weightView.element(at: 2).bitPattern
        sum &+= UInt32(truncatingIfNeeded: try labelView.string(at: 1).count)
        return sum
    } catch {
        return 0x8000_0000 | UInt32(error.rawValue)
    }
}

/// A string view returned from a function keeps the lifetime of its input.
@_lifetime(copy bytes)
public func firstString(_ bytes: Span<UInt8>) throws(FlatBufferError) -> FBStringView {
    try BufferReader(bytes).root().requiredString(slot: 0)
}
