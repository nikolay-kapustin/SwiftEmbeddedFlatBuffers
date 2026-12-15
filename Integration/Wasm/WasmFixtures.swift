// The smaller fixtures for the Wasm exchange: builders and comparisons of
// every value, without any heap use. Expected values are written out here
// independently of the builders and of FixtureTool. A comparison returns 0
// or the number of the first check that failed.

import FlatBuffersCore
import FixtureSchemas

enum RootKind: TableKind {}
enum ChildKind: TableKind {}
enum StructKind {}
enum AnyUnion {}

typealias Builder = FlatBufferBuilder<25>

/// A float field whose source value is `value`: compared by bits when it is
/// written, whoever wrote it; a writer may only leave out a zero.
func holds(_ t: borrowing TableReader, _ slot: Int, _ value: Float64) throws(FlatBufferError) -> Bool {
    let bits = try t.float64(slot: slot).bitPattern
    return try t.has(slot: slot) ? bits == value.bitPattern : bits == 0 && value == 0
}

func holds(_ t: borrowing TableReader, _ slot: Int, _ value: Float32) throws(FlatBufferError) -> Bool {
    let bits = try t.float32(slot: slot).bitPattern
    return try t.has(slot: slot) ? bits == value.bitPattern : bits == 0 && value == 0
}

/// A string field; `text` nil means it must be absent.
func holds(_ t: borrowing TableReader, _ slot: Int, _ text: StaticString?) throws(FlatBufferError) -> Bool {
    guard let view = try t.string(slot: slot) else { return text == nil }
    guard let text else { return false }
    return try equal(view, text)
}

// MARK: - Sample.fbs

func buildSample(_ b: inout Builder, _ fixture: Fixture) throws(FlatBufferError) {
    try b.startTable(fieldCount: 1)
    try b.add(slot: 0, value: UInt16(42), default: 0)
    let root = try b.endTable(as: RootKind.self)
    try b.finish(root: root, framing: fixture.framing, identifier: fixture.identifier)
}

func checkSample(_ t: borrowing TableReader) throws(FlatBufferError) -> UInt32 {
    try t.uint16(slot: 0) == 42 ? 0 : 300
}

// MARK: - Fields.fbs

func buildFieldsChild(_ b: inout Builder) throws(FlatBufferError) -> Offset<ChildKind> {
    try b.startTable(fieldCount: 15)
    try b.add(slot: 5, value: Int32(42), default: 0)
    return try b.endTable(as: ChildKind.self)
}

func buildFields(_ b: inout Builder, _ fixture: Fixture) throws(FlatBufferError) {
    if fixture == .fieldsValues {
        let child = try buildFieldsChild(&b)
        let other = try buildFieldsChild(&b)
        try b.startTable(fieldCount: 15)
        try b.add(slot: 7, value: Int64.min, default: 0)
        try b.add(slot: 8, value: UInt64.max, default: 0)
        try b.add(slot: 10, value: -0.0 as Float64, default: 0)  // compared by bits: kept
        try b.addOffset(slot: 13, target: child)
        try b.addOffset(slot: 14, target: other)
        try b.add(slot: 5, value: Int32.min, default: 0)
        try b.add(slot: 6, value: UInt32.max, default: 0)
        try b.add(slot: 9, value: 24.5 as Float32, default: 0)
        try b.add(slot: 11, value: Int32(7), default: 7)         // the default: skipped
        try b.add(slot: 3, value: Int16.min, default: 0)
        try b.add(slot: 4, value: UInt16(42), default: 0)
        try b.addOptional(slot: 12, value: UInt16(0))            // a present zero
        try b.add(slot: 0, value: true, default: false)
        try b.add(slot: 1, value: Int8.min, default: 0)
        try b.add(slot: 2, value: UInt8.max, default: 0)
    } else {
        try b.startTable(fieldCount: 15)
    }
    let root = try b.endTable(as: RootKind.self)
    try b.finish(root: root, identifier: fixture.identifier)
}

/// Every slot absent except `only`.
func isEmpty(_ t: borrowing TableReader, except only: Int = -1) throws(FlatBufferError) -> Bool {
    var slot = 0
    while slot < 15 {
        if slot != only, try t.has(slot: slot) { return false }
        slot &+= 1
    }
    return true
}

func checkFieldsValues(_ t: borrowing TableReader) throws(FlatBufferError) -> UInt32 {
    guard try t.bool(slot: 0), try t.int8(slot: 1) == .min, try t.uint8(slot: 2) == .max else { return 310 }
    guard try t.int16(slot: 3) == .min, try t.uint16(slot: 4) == 42 else { return 311 }
    guard try t.int32(slot: 5) == .min, try t.uint32(slot: 6) == .max else { return 312 }
    guard try t.int64(slot: 7) == .min, try t.uint64(slot: 8) == .max else { return 313 }
    guard try holds(t, 9, 24.5 as Float32), try holds(t, 10, -0.0 as Float64) else { return 314 }
    guard try t.int32(slot: 11, default: 7) == 7, try t.optionalUInt16(slot: 12) == 0 else { return 315 }
    let child = try t.requiredTable(slot: 13)
    guard try child.int32(slot: 5) == 42, try isEmpty(child, except: 5) else { return 316 }
    let other = try t.requiredTable(slot: 14)
    guard try other.int32(slot: 5) == 42, try isEmpty(other, except: 5) else { return 317 }
    return 0
}

func checkFieldsEmpty(_ t: borrowing TableReader) throws(FlatBufferError) -> UInt32 {
    guard try isEmpty(t) else { return 320 }
    guard try t.int32(slot: 11, default: 7) == 7, try t.optionalUInt16(slot: 12) == nil else { return 321 }
    return 0
}

// MARK: - Evolution/ItemV1.fbs, ItemV2.fbs

func buildItem(_ b: inout Builder, _ fixture: Fixture) throws(FlatBufferError) {
    if fixture == .itemV1 {
        try b.startTable(fieldCount: 2)
        try b.add(slot: 1, value: UInt32(2), default: 0)
        try b.add(slot: 0, value: UInt16(1), default: 0)
    } else {
        try b.startTable(fieldCount: 5)
        try b.add(slot: 0, value: UInt16(6), default: 0)
        let e = try b.endTable(as: ChildKind.self)
        try b.startTable(fieldCount: 5)
        try b.addOffset(slot: 4, target: e)
        try b.add(slot: 2, value: Int32(-5), default: 7)
        try b.add(slot: 1, value: UInt32(4), default: 0)
        try b.addOptional(slot: 3, value: UInt16(0))
        try b.add(slot: 0, value: UInt16(3), default: 0)
    }
    let root = try b.endTable(as: RootKind.self)
    try b.finish(root: root, identifier: fixture.identifier)
}

/// Both messages are read with the V2 fields: new ones at their defaults.
func checkItemV1(_ t: borrowing TableReader) throws(FlatBufferError) -> UInt32 {
    guard try t.uint16(slot: 0) == 1, try t.uint32(slot: 1) == 2 else { return 330 }
    guard try t.int32(slot: 2, default: 7) == 7, try t.optionalUInt16(slot: 3) == nil else { return 331 }
    return try t.has(slot: 4) ? 332 : 0
}

func checkItemV2(_ t: borrowing TableReader) throws(FlatBufferError) -> UInt32 {
    guard try t.uint16(slot: 0) == 3, try t.uint32(slot: 1) == 4 else { return 340 }
    guard try t.int32(slot: 2, default: 7) == -5, try t.optionalUInt16(slot: 3) == 0 else { return 341 }
    let e = try t.requiredTable(slot: 4)
    guard try e.uint16(slot: 0) == 6, try e.uint32(slot: 1) == 0, try e.int32(slot: 2, default: 7) == 7,
          try e.optionalUInt16(slot: 3) == nil, try !e.has(slot: 4) else { return 342 }
    return 0
}

// MARK: - Collections.fbs

func buildCollectionItem(
    _ b: inout Builder, _ id: UInt32, _ name: StaticString?
) throws(FlatBufferError) -> Offset<ChildKind> {
    var text: Offset<StringRef>? = nil
    if let name { text = try string(&b, name) }
    try b.startTable(fieldCount: 2)
    try b.add(slot: 0, value: id, default: 0)
    if let text { try b.addOffset(slot: 1, target: text) }
    return try b.endTable(as: ChildKind.self)
}

func appendPoint(_ b: inout Builder, _ x: Float32, _ y: Float32, _ z: Float32) throws(FlatBufferError) {
    var point = try StructBuffer<12>()
    try point.store(x, at: 0)
    try point.store(y, at: 4)
    try point.store(z, at: 8)
    try b.appendStruct(&point)
}

func appendPadded(_ b: inout Builder, _ u: UInt32, _ v: UInt8) throws(FlatBufferError) {
    var padded = try StructBuffer<8>()
    try padded.store(u, at: 0)
    try padded.store(v, at: 4)
    try b.appendStruct(&padded)
}

func wideStruct(_ v: UInt64, _ k: Int8) throws(FlatBufferError) -> StructBuffer<16> {
    var wide = try StructBuffer<16>()
    try wide.store(v, at: 0)
    try wide.store(k, at: 8)
    return wide
}

func buildCollections(_ b: inout Builder, _ fixture: Fixture) throws(FlatBufferError) {
    let name = try string(&b, "FlatBuffers")
    let empty = try string(&b, "")
    let nul = try string(&b, "a\0b")
    let multi = try string(&b, "Привет, 世界 😀")
    let u8Values: InlineArray<5, UInt8> = [0, 1, 127, 128, 255]
    let i16Values: InlineArray<5, Int16> = [.min, -1, 0, 1, .max]
    let u64Values: InlineArray<3, UInt64> = [0, 9_007_199_254_740_993, .max]
    let f64Values: InlineArray<3, Float64> = [-0.0, 1.5, -2.25]
    let boolValues: InlineArray<3, Bool> = [true, false, true]
    let u8s = try b.createVector(u8Values.span)
    let i16s = try b.createVector(i16Values.span)
    let u64s = try b.createVector(u64Values.span)
    let emptyU64s = try b.createVector(u64Values.span.extracting(0 ..< 0))
    let f64s = try b.createVector(f64Values.span)
    let bools = try b.createVector(boolValues.span)
    var nameList = InlineArray<3, Offset<StringRef>>(repeating: try string(&b, "alpha"))
    nameList[1] = try string(&b, "")
    nameList[2] = try string(&b, "γ")
    let names = try b.createStringVector(nameList.span)
    var itemList = InlineArray<3, Offset<ChildKind>>(repeating: try buildCollectionItem(&b, 1, "one"))
    itemList[1] = try buildCollectionItem(&b, 2, nil)
    itemList[2] = try buildCollectionItem(&b, 3, "")
    let items = try b.createTableVector(itemList.span)

    // Struct vectors are written last element first.
    try b.startStructVector(count: 2, size: 12, alignment: 4)
    try appendPoint(&b, -1.5, 0, 0.25)
    try appendPoint(&b, 1, 2, 3)
    let points = try b.endStructVector(as: StructKind.self)
    try b.startStructVector(count: 3, size: 8, alignment: 4)
    try appendPadded(&b, 5, 6)
    try appendPadded(&b, 3, 4)
    try appendPadded(&b, 1, 2)
    let padded = try b.endStructVector(as: StructKind.self)
    try b.startStructVector(count: 2, size: 16, alignment: 16)
    var wide = try wideStruct(2, -2)
    try b.appendStruct(&wide)
    wide = try wideStruct(1, 1)
    try b.appendStruct(&wide)
    let wides = try b.endStructVector(as: StructKind.self)

    var mixed = try StructBuffer<12>()
    try mixed.store(UInt8.max, at: 0)
    try mixed.store(UInt32.max, at: 4)
    try mixed.store(UInt16.max, at: 8)
    var nested = try StructBuffer<20>()
    try nested.store(UInt8(1), at: 0)
    try nested.store(UInt32(2), at: 4)
    try nested.store(UInt16(3), at: 8)
    try nested.store(Int8(-1), at: 12)
    try nested.store(UInt16(10), at: 14)
    try nested.store(UInt16(20), at: 16)
    try nested.store(UInt16(30), at: 18)
    wide = try wideStruct(.max, .min)

    try b.startTable(fieldCount: 20)
    try b.addStruct(slot: 14, buffer: &wide, alignment: 16)
    try b.addOffset(slot: 0, target: name)
    try b.addOffset(slot: 1, target: empty)
    try b.addOffset(slot: 2, target: nul)
    try b.addOffset(slot: 3, target: multi)
    try b.addOffset(slot: 4, target: u8s)
    try b.addOffset(slot: 5, target: i16s)
    try b.addOffset(slot: 6, target: u64s)
    try b.addOffset(slot: 7, target: emptyU64s)
    try b.addOffset(slot: 8, target: f64s)
    try b.addOffset(slot: 9, target: bools)
    try b.addOffset(slot: 10, target: names)
    try b.addOffset(slot: 11, target: items)
    try b.addOffset(slot: 15, target: points)
    try b.addOffset(slot: 16, target: padded)
    try b.addOffset(slot: 17, target: wides)
    try b.addStruct(slot: 13, buffer: &nested, alignment: 4)
    try b.addStruct(slot: 12, buffer: &mixed, alignment: 4)
    let root = try b.endTable(as: RootKind.self)
    try b.finish(root: root, framing: fixture.framing, identifier: fixture.identifier)
}

func isItem(_ t: borrowing TableReader, _ id: UInt32, _ name: StaticString?) throws(FlatBufferError) -> Bool {
    guard try t.uint32(slot: 0) == id else { return false }
    return try holds(t, 1, name)
}

func isPoint(_ s: borrowing StructView, _ x: Float32, _ y: Float32, _ z: Float32) throws(FlatBufferError) -> Bool {
    guard try s.scalar(Float32.self, at: 0) == x, try s.scalar(Float32.self, at: 4) == y,
          try s.scalar(Float32.self, at: 8) == z else { return false }
    return true
}

func isPadded(_ s: borrowing StructView, _ u: UInt32, _ b: UInt8) throws(FlatBufferError) -> Bool {
    guard try s.scalar(UInt32.self, at: 0) == u, try s.scalar(UInt8.self, at: 4) == b else { return false }
    return true
}

func isWide(_ s: borrowing StructView, _ v: UInt64, _ k: Int8) throws(FlatBufferError) -> Bool {
    guard try s.scalar(UInt64.self, at: 0) == v, try s.scalar(Int8.self, at: 8) == k else { return false }
    return true
}

func isMixed(_ s: borrowing StructView, _ a: UInt8, _ b: UInt32, _ c: UInt16) throws(FlatBufferError) -> Bool {
    guard try s.scalar(UInt8.self, at: 0) == a, try s.scalar(UInt32.self, at: 4) == b,
          try s.scalar(UInt16.self, at: 8) == c else { return false }
    return true
}

func checkCollections(_ t: borrowing TableReader) throws(FlatBufferError) -> UInt32 {
    guard try holds(t, 0, "FlatBuffers"), try holds(t, 1, ""), try holds(t, 2, "a\0b"),
          try holds(t, 3, "Привет, 世界 😀"), try holds(t, 18, nil as StaticString?) else { return 350 }
    guard let u8s = try t.vector(of: UInt8.self, slot: 4), u8s.count == 5,
          try u8s.element(at: 0) == 0, try u8s.element(at: 1) == 1, try u8s.element(at: 2) == 127,
          try u8s.element(at: 3) == 128, try u8s.element(at: 4) == 255 else { return 351 }
    guard let i16s = try t.vector(of: Int16.self, slot: 5), i16s.count == 5,
          try i16s.element(at: 0) == .min, try i16s.element(at: 1) == -1, try i16s.element(at: 2) == 0,
          try i16s.element(at: 3) == 1, try i16s.element(at: 4) == .max else { return 352 }
    guard let u64s = try t.vector(of: UInt64.self, slot: 6), u64s.count == 3, try u64s.element(at: 0) == 0,
          try u64s.element(at: 1) == 9_007_199_254_740_993, try u64s.element(at: 2) == .max else { return 353 }
    guard let none = try t.vector(of: UInt64.self, slot: 7), none.count == 0 else { return 354 }
    // Elements are always written: the sign of zero is kept by every writer.
    guard let f64s = try t.vector(of: Float64.self, slot: 8), f64s.count == 3,
          try f64s.element(at: 0).bitPattern == 0x8000_0000_0000_0000, try f64s.element(at: 1) == 1.5,
          try f64s.element(at: 2) == -2.25 else { return 355 }
    guard let bools = try t.vector(of: Bool.self, slot: 9), bools.count == 3, try bools.element(at: 0),
          try !bools.element(at: 1), try bools.element(at: 2) else { return 356 }
    guard let names = try t.stringVector(slot: 10), names.count == 3, try equal(try names.string(at: 0), "alpha"),
          try equal(try names.string(at: 1), ""), try equal(try names.string(at: 2), "γ") else { return 357 }
    guard let items = try t.tableVector(of: ChildKind.self, slot: 11), items.count == 3,
          try isItem(try items.table(at: 0), 1, "one"), try isItem(try items.table(at: 1), 2, nil),
          try isItem(try items.table(at: 2), 3, "") else { return 358 }
    guard let mixed = try t.structField(slot: 12, size: 12, alignment: 4),
          try isMixed(mixed, .max, .max, .max) else { return 359 }
    guard let nested = try t.structField(slot: 13, size: 20, alignment: 4),
          try isMixed(try nested.nested(at: 0, size: 12, alignment: 4), 1, 2, 3),
          try nested.scalar(Int8.self, at: 12) == -1, try nested.scalar(UInt16.self, at: 14) == 10,
          try nested.scalar(UInt16.self, at: 16) == 20, try nested.scalar(UInt16.self, at: 18) == 30
    else { return 360 }
    guard let wide = try t.structField(slot: 14, size: 16, alignment: 16), try isWide(wide, .max, .min)
    else { return 361 }
    guard let points = try t.structVector(of: StructKind.self, slot: 15, size: 12, alignment: 4), points.count == 2,
          try isPoint(try points.structElement(at: 0), 1, 2, 3),
          try isPoint(try points.structElement(at: 1), -1.5, 0, 0.25) else { return 362 }
    guard let padded = try t.structVector(of: StructKind.self, slot: 16, size: 8, alignment: 4), padded.count == 3,
          try isPadded(try padded.structElement(at: 0), 1, 2), try isPadded(try padded.structElement(at: 1), 3, 4),
          try isPadded(try padded.structElement(at: 2), 5, 6) else { return 363 }
    guard let wides = try t.structVector(of: StructKind.self, slot: 17, size: 16, alignment: 16), wides.count == 2,
          try isWide(try wides.structElement(at: 0), 1, 1), try isWide(try wides.structElement(at: 1), 2, -2)
    else { return 364 }
    return try t.has(slot: 19) ? 365 : 0
}

// MARK: - Evolution/EnvelopeV1.fbs, EnvelopeV2.fbs

func ping(_ b: inout Builder, _ seq: UInt32) throws(FlatBufferError) -> UnionOffset<AnyUnion> {
    try b.startTable(fieldCount: 1)
    try b.add(slot: 0, value: seq, default: 0)
    return try UnionOffset(tag: 1, target: try b.endTable(as: ChildKind.self))
}

func pong(_ b: inout Builder, _ seq: UInt32, _ note: StaticString) throws(FlatBufferError) -> UnionOffset<AnyUnion> {
    let text = try string(&b, note)
    try b.startTable(fieldCount: 2)
    try b.addOffset(slot: 1, target: text)
    try b.add(slot: 0, value: seq, default: 0)
    return try UnionOffset(tag: 2, target: try b.endTable(as: ChildKind.self))
}

func buildEnvelope(_ b: inout Builder, _ fixture: Fixture) throws(FlatBufferError) {
    let new = fixture == .envelopeV2
    var list = InlineArray<3, UnionOffset<AnyUnion>>(repeating: try ping(&b, new ? 11 : 2))
    if new {
        list[1] = try pong(&b, 12, "x")
        list[2] = try ping(&b, 13)
    } else {
        list[1] = try ping(&b, 3)
    }
    let messages = try b.createUnionVector(list.span.extracting(0 ..< (new ? 3 : 2)))
    let message = new ? try pong(&b, 10, "new") : try ping(&b, 1)
    try b.startTable(fieldCount: new ? 6 : 5)
    try b.addUnion(typeSlot: 1, valueSlot: 2, value: message)
    try b.addUnionVector(typeSlot: 3, valueSlot: 4, vector: messages)
    if new { try b.add(slot: 5, value: UInt16(9), default: 5) }
    try b.add(slot: 0, value: new ? UInt8(2) : UInt8(1), default: 0)
    let root = try b.endTable(as: RootKind.self)
    try b.finish(root: root, identifier: fixture.identifier)
}

/// Ping (`note` nil) or Pong.
func isMessage(_ u: borrowing UnionReader, _ seq: UInt32, _ note: StaticString?) throws(FlatBufferError) -> Bool {
    guard u.tag == (note == nil ? 1 : 2) else { return false }
    let t = try u.table()
    guard try t.uint32(slot: 0) == seq else { return false }
    return try holds(t, 1, note)
}

func checkEnvelopeV1(_ t: borrowing TableReader) throws(FlatBufferError) -> UInt32 {
    guard try t.uint8(slot: 0) == 1, try !t.has(slot: 5) else { return 380 }
    guard let one = try t.union(typeSlot: 1, valueSlot: 2), try isMessage(one, 1, nil) else { return 381 }
    guard let list = try t.unionVector(typeSlot: 3, valueSlot: 4), list.count == 2 else { return 382 }
    guard let m0 = try list.element(at: 0), try isMessage(m0, 2, nil) else { return 383 }
    guard let m1 = try list.element(at: 1), try isMessage(m1, 3, nil) else { return 384 }
    return 0
}

func checkEnvelopeV2(_ t: borrowing TableReader) throws(FlatBufferError) -> UInt32 {
    guard try t.uint8(slot: 0) == 2, try t.uint16(slot: 5, default: 5) == 9 else { return 390 }
    guard let one = try t.union(typeSlot: 1, valueSlot: 2), try isMessage(one, 10, "new") else { return 391 }
    guard let list = try t.unionVector(typeSlot: 3, valueSlot: 4), list.count == 3 else { return 392 }
    guard let m0 = try list.element(at: 0), try isMessage(m0, 11, nil) else { return 393 }
    guard let m1 = try list.element(at: 1), try isMessage(m1, 12, "x") else { return 394 }
    guard let m2 = try list.element(at: 2), try isMessage(m2, 13, nil) else { return 395 }
    return 0
}

// MARK: - UnionVector.fbs

func point(_ b: inout Builder, _ x: Int32, _ y: Int32) throws(FlatBufferError) -> UnionOffset<AnyUnion> {
    try b.startTable(fieldCount: 2)
    try b.add(slot: 0, value: x, default: 0)
    try b.add(slot: 1, value: y, default: 0)
    return try UnionOffset(tag: 1, target: try b.endTable(as: ChildKind.self))
}

func label(_ b: inout Builder, _ text: StaticString) throws(FlatBufferError) -> UnionOffset<AnyUnion> {
    let target = try string(&b, text)
    try b.startTable(fieldCount: 1)
    try b.addOffset(slot: 0, target: target)
    return try UnionOffset(tag: 2, target: try b.endTable(as: ChildKind.self))
}

func buildScene(_ b: inout Builder, _ fixture: Fixture) throws(FlatBufferError) {
    var shapes: UnionVectorOffset<AnyUnion>? = nil
    var single: UnionOffset<AnyUnion>? = nil
    var id: UInt32 = 5
    if fixture != .unionVectorAbsent {
        let mixed = fixture == .unionVectorMixed
        var list = InlineArray<4, UnionOffset<AnyUnion>>(repeating: try point(&b, 1, -2))
        if mixed {
            list[1] = try label(&b, "alpha")
            list[2] = try point(&b, .max, .min)
            list[3] = try label(&b, "")
            single = try label(&b, "one")
        }
        shapes = try b.createUnionVector(list.span.extracting(0 ..< (mixed ? 4 : 0)))
        id = mixed ? 2 : 1
    }
    try b.startTable(fieldCount: 5)
    if let shapes { try b.addUnionVector(typeSlot: 0, valueSlot: 1, vector: shapes) }
    try b.addUnion(typeSlot: 2, valueSlot: 3, value: single)
    try b.add(slot: 4, value: id, default: 0)
    let root = try b.endTable(as: RootKind.self)
    try b.finish(root: root, identifier: fixture.identifier)
}

func isPoint(_ u: borrowing UnionReader, _ x: Int32, _ y: Int32) throws(FlatBufferError) -> Bool {
    guard u.tag == 1 else { return false }
    let t = try u.table()
    guard try t.int32(slot: 0) == x, try t.int32(slot: 1) == y else { return false }
    return true
}

func isLabel(_ u: borrowing UnionReader, _ text: StaticString) throws(FlatBufferError) -> Bool {
    guard u.tag == 2 else { return false }
    return try holds(try u.table(), 0, text)
}

func checkScene(_ t: borrowing TableReader, _ fixture: Fixture) throws(FlatBufferError) -> UInt32 {
    let mixed = fixture == .unionVectorMixed
    guard try t.uint32(slot: 4) == (mixed ? 2 : fixture == .unionVectorEmpty ? 1 : 5) else { return 400 }
    if let single = try t.union(typeSlot: 2, valueSlot: 3) {
        guard mixed, try isLabel(single, "one") else { return 401 }
    } else if mixed {
        return 402
    }
    guard let shapes = try t.unionVector(typeSlot: 0, valueSlot: 1) else {
        return fixture == .unionVectorAbsent ? 0 : 403
    }
    guard fixture != .unionVectorAbsent, shapes.count == (mixed ? 4 : 0) else { return 404 }
    if !mixed { return 0 }
    guard let s0 = try shapes.element(at: 0), try isPoint(s0, 1, -2) else { return 405 }
    guard let s1 = try shapes.element(at: 1), try isLabel(s1, "alpha") else { return 406 }
    guard let s2 = try shapes.element(at: 2), try isPoint(s2, .max, .min) else { return 407 }
    guard let s3 = try shapes.element(at: 3), try isLabel(s3, "") else { return 408 }
    return 0
}
