// The corrupted-message corpus (specification §6, stage 6), one source for
// the host tests, Wasm, QEMU and the ESP32-C6 board. It mutates official
// flatc binaries in a caller-owned buffer and gives every mutant to the full
// verifier and, whatever that said, to a reader that touches every field.
//
// Checked on every platform:
// - nothing traps or hangs;
// - a mutant the verifier accepts reads without any error (`violations`);
// - all outcomes (error codes, summaries, values read) fold into the same
//   `digest` as on the host (`expectedDigest`).

import FlatBuffersCore
import TelemetryBindings

/// The fixture a run starts from; the caller passes its bytes.
public enum CorpusBase {
    public static let telemetry = 0
    public static let telemetryMinimal = 1
    public static let unionVectorMixed = 2
    public static let count = 3
}

/// The kind of damage.
public enum CorpusKind {
    /// Every length from 0 to one byte short.
    public static let truncation = 0
    /// Every byte, seven replacements each.
    public static let byte = 1
    /// Every aligned 16-bit and 32-bit word: vtable entries, counts,
    /// references and soffsets get boundary values.
    public static let word = 2
    /// `randomCount` mutants of 1...8 random edits with a fixed seed.
    public static let random = 3
    public static let count = 4
}

public let randomCount = 1500

public struct CorpusResult: Equatable, Sendable {
    public var mutants: UInt32 = 0
    /// Mutants the verifier accepted.
    public var accepted: UInt32 = 0
    /// Accepted mutants the reader then refused: must stay 0.
    public var violations: UInt32 = 0
    public var digest: UInt32 = 2_166_136_261
}

/// Digest of every (base, kind) on the host. When a change of error codes or
/// check order is intended, copy the new values from the failing host test.
public func expectedDigest(base: Int, kind: Int) -> UInt32 {
    switch (base, kind) {
    case (0, 0): return 0xC8441EFF
    case (0, 1): return 0x4069B3D5
    case (0, 2): return 0x7A0B09A4
    case (0, 3): return 0x2C1783B5
    case (1, 0): return 0xC0FB686D
    case (1, 1): return 0x0A9C6AA9
    case (1, 2): return 0x8BFA2E67
    case (1, 3): return 0xCF6EAC8D
    case (2, 0): return 0x3BB0D4A5
    case (2, 1): return 0x344B13AC
    case (2, 2): return 0x3F48914B
    case (2, 3): return 0xA1F33EF8
    default: return 0
    }
}

/// Runs one kind of damage on `original`. `scratch` holds at least as many
/// bytes as `original`; its content does not matter.
public func runCorpus(
    base: Int, kind: Int, original: Span<UInt8>, scratch: inout MutableSpan<UInt8>
) -> CorpusResult {
    var result = CorpusResult()
    let n = original.count
    guard n >= 8, scratch.count >= n else { return result }
    restore(original, into: &scratch, from: 0, to: n)

    switch kind {
    case CorpusKind.truncation:
        var length = 0
        while length < n {
            judge(scratch.span.extracting(0 ..< length), base: base, into: &result)
            length &+= 1
        }
    case CorpusKind.byte:
        var p = 0
        while p < n {
            let old = original[p]
            var variant = 0
            while variant < 7 {
                switch variant {
                case 0: scratch[p] = 0
                case 1: scratch[p] = 0xFF
                case 2: scratch[p] = 0x80
                case 3: scratch[p] = old ^ 1
                case 4: scratch[p] = old &+ 1
                case 5: scratch[p] = old &- 1
                default: scratch[p] = old &+ 4
                }
                judge(scratch.span.extracting(0 ..< n), base: base, into: &result)
                variant &+= 1
            }
            scratch[p] = old
            p &+= 1
        }
    case CorpusKind.word:
        var p = 0
        while p &+ 4 <= n {
            var variant = 0
            while variant < 7 {
                storeHalf(boundaryHalf(variant), into: &scratch, at: p)
                judge(scratch.span.extracting(0 ..< n), base: base, into: &result)
                variant &+= 1
            }
            if p & 3 == 0 {
                variant = 0
                while variant < 10 {
                    storeWord(boundaryWord(variant, at: p, length: n), into: &scratch, at: p)
                    judge(scratch.span.extracting(0 ..< n), base: base, into: &result)
                    variant &+= 1
                }
            }
            restore(original, into: &scratch, from: p, to: p &+ 4)
            p &+= 2
        }
    default:
        var random = Random(seed: 0x5EED_0001 &+ UInt32(truncatingIfNeeded: base))
        var i = 0
        while i < randomCount {
            restore(original, into: &scratch, from: 0, to: n)
            var edits = random.below(8) &+ 1
            while edits > 0 {
                let value = random.next()
                switch random.below(4) {
                case 0: scratch[random.below(n)] = UInt8(truncatingIfNeeded: value)
                case 1:
                    let p = random.below(n &- 1) & ~1
                    storeHalf(UInt16(truncatingIfNeeded: value & 0x3F), into: &scratch, at: p)
                case 2:
                    let p = random.below(n &- 3) & ~3
                    storeWord(value & 0x1FF, into: &scratch, at: p)
                default:
                    let p = random.below(n &- 3) & ~3
                    storeWord(boundaryWord(Int(value & 7), at: p, length: n), into: &scratch, at: p)
                }
                edits &-= 1
            }
            // One in eight is also cut short.
            let length = random.below(8) == 0 ? random.below(n) : n
            judge(scratch.span.extracting(0 ..< length), base: base, into: &result)
            i &+= 1
        }
    }
    return result
}

// MARK: - One mutant

/// Budgets of the corpus: above every fixture, low enough to end quickly.
let corpusLimits = VerificationLimits(maxDepth: 8, maxObjects: 64, maxBytes: 4096)

func judge(_ bytes: Span<UInt8>, base: Int, into result: inout CorpusResult) {
    result.mutants &+= 1
    var hash = result.digest
    var accepted = false
    do throws(FlatBufferError) {
        let summary = base == CorpusBase.unionVectorMixed
            ? try FlatBufferVerifier<SceneRules, 4>.verifyRoot(
                bytes, rootType: 0, identifier: sceneIdentifier, limits: corpusLimits)
            : try Frame.verify(bytes, limits: corpusLimits)
        accepted = true
        fold(UInt32(truncatingIfNeeded: summary.objects), into: &hash)
        fold(UInt32(truncatingIfNeeded: summary.bytes), into: &hash)
        fold(UInt32(truncatingIfNeeded: summary.depth), into: &hash)
        fold(UInt32(truncatingIfNeeded: summary.unknownUnionTags), into: &hash)
    } catch {
        fold(0xE000_0000 | UInt32(error.rawValue), into: &hash)
    }
    do throws(FlatBufferError) {
        if base == CorpusBase.unionVectorMixed {
            try readScene(bytes, into: &hash)
        } else {
            try readFrame(bytes, into: &hash)
        }
    } catch {
        fold(0xF000_0000 | UInt32(error.rawValue), into: &hash)
        if accepted { result.violations &+= 1 }
    }
    if accepted { result.accepted &+= 1 }
    result.digest = hash
}

/// FNV-1a step over a whole word.
@inline(__always)
func fold(_ value: UInt32, into hash: inout UInt32) {
    hash = (hash ^ value) &* 16_777_619
}

@inline(__always)
func fold(_ value: UInt64, into hash: inout UInt32) {
    fold(UInt32(truncatingIfNeeded: value), into: &hash)
    fold(UInt32(truncatingIfNeeded: value &>> (32 as UInt64)), into: &hash)
}

func fold(_ text: borrowing FBStringView, into hash: inout UInt32) throws(FlatBufferError) {
    let bytes = try text.validatedUTF8()
    fold(UInt32(truncatingIfNeeded: bytes.count), into: &hash)
    var i = 0
    while i < bytes.count {
        fold(UInt32(bytes[i]), into: &hash)
        i &+= 1
    }
}

// MARK: - Reading everything

func readFrame(_ bytes: Span<UInt8>, into hash: inout UInt32) throws(FlatBufferError) {
    let f = try Frame.root(from: bytes)
    fold(UInt32(try f.b() ? 1 : 0), into: &hash)
    fold(UInt32(truncatingIfNeeded: try f.i8()), into: &hash)
    fold(UInt32(try f.u8()), into: &hash)
    fold(UInt32(truncatingIfNeeded: try f.i16()), into: &hash)
    fold(UInt32(try f.u16()), into: &hash)
    fold(UInt32(bitPattern: try f.i32()), into: &hash)
    fold(try f.u32(), into: &hash)
    fold(UInt64(bitPattern: try f.i64()), into: &hash)
    fold(try f.u64(), into: &hash)
    fold(try f.f32().bitPattern, into: &hash)
    fold(try f.f64().bitPattern, into: &hash)
    fold(UInt32(try f.mode().rawValue), into: &hash)
    fold(UInt32(bitPattern: try f.limit()), into: &hash)
    if let battery = try f.battery() { fold(UInt32(battery), into: &hash) }
    if let stamp = try f.stamp() {
        fold(try stamp.seconds(), into: &hash)
        fold(try stamp.nanos(), into: &hash)
    }
    if let position = try f.position() { try readVector(position, into: &hash) }
    if let name = try f.name() { try fold(name, into: &hash) }
    if let tags = try f.tags() {
        fold(UInt32(truncatingIfNeeded: tags.count), into: &hash)
        var i = 0
        while i < tags.count {
            try fold(try tags.string(at: i), into: &hash)
            i &+= 1
        }
    }
    if let samples = try f.samples() {
        fold(UInt32(truncatingIfNeeded: samples.count), into: &hash)
        var i = 0
        while i < samples.count {
            fold(UInt32(truncatingIfNeeded: try samples.element(at: i)), into: &hash)
            i &+= 1
        }
    }
    if let path = try f.path() {
        fold(UInt32(truncatingIfNeeded: path.count), into: &hash)
        var i = 0
        while i < path.count {
            try readVector(Vec3(try path.structElement(at: i)), into: &hash)
            i &+= 1
        }
    }
    if let readings = try f.readings() {
        fold(UInt32(truncatingIfNeeded: readings.count), into: &hash)
        var i = 0
        while i < readings.count {
            try readReading(Reading(try readings.table(at: i)), into: &hash)
            i &+= 1
        }
    }
    // Every reference points forward, so the parent chain ends.
    var device = try f.device()
    while true {
        try fold(try device.name(), into: &hash)
        fold(try device.serial(), into: &hash)
        guard let parent = try device.parent() else { break }
        device = parent
    }
    if let event = try f.event() {
        switch event {
        case .reading(let reading): try readReading(reading, into: &hash)
        case .alarm(let alarm):
            fold(UInt32(try alarm.code()), into: &hash)
            try fold(try alarm.message(), into: &hash)
        case .unknown(let tag): fold(0xA000_0000 | UInt32(tag), into: &hash)
        }
    }
    if let calibration = try f.calibration() {
        fold(try calibration.offset().bitPattern, into: &hash)
        fold(try calibration.gain().bitPattern, into: &hash)
    }
}

func readVector(_ v: borrowing Vec3, into hash: inout UInt32) throws(FlatBufferError) {
    fold(try v.x().bitPattern, into: &hash)
    fold(try v.y().bitPattern, into: &hash)
    fold(try v.z().bitPattern, into: &hash)
}

func readReading(_ r: borrowing Reading, into hash: inout UInt32) throws(FlatBufferError) {
    fold(try r.sensor(), into: &hash)
    fold(try r.value().bitPattern, into: &hash)
    if let label = try r.label() { try fold(label, into: &hash) }
}

/// "UVEC", Integration/Schema/UnionVector.fbs.
let sceneIdentifier = FileIdentifier(0x55, 0x56, 0x45, 0x43)

/// UnionVector.fbs: 0 Scene, 1 Point, 2 Label; union 0 Shape.
enum SceneRules: VerificationSchema {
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

func readScene(_ bytes: Span<UInt8>, into hash: inout UInt32) throws(FlatBufferError) {
    let scene = try BufferReader(bytes).root(identifier: sceneIdentifier)
    if let shapes = try scene.unionVector(typeSlot: 0, valueSlot: 1) {
        fold(UInt32(truncatingIfNeeded: shapes.count), into: &hash)
        var i = 0
        while i < shapes.count {
            if let shape = try shapes.element(at: i) {
                try readShape(shape, into: &hash)
            } else {
                fold(UInt32(0xB000_0000), into: &hash)
            }
            i &+= 1
        }
    }
    if let single = try scene.union(typeSlot: 2, valueSlot: 3) { try readShape(single, into: &hash) }
    fold(try scene.uint32(slot: 4), into: &hash)
}

func readShape(_ shape: borrowing UnionReader, into hash: inout UInt32) throws(FlatBufferError) {
    fold(UInt32(shape.tag), into: &hash)
    switch shape.tag {
    case 1:
        let point = try shape.table()
        fold(UInt32(bitPattern: try point.int32(slot: 0)), into: &hash)
        fold(UInt32(bitPattern: try point.int32(slot: 1)), into: &hash)
    case 2:
        let label = try shape.table()
        if let text = try label.string(slot: 0) { try fold(text, into: &hash) }
    default: break
    }
}

// MARK: - Damage

func restore(_ original: Span<UInt8>, into scratch: inout MutableSpan<UInt8>, from start: Int, to end: Int) {
    var i = start
    while i < end {
        scratch[i] = original[i]
        i &+= 1
    }
}

func storeHalf(_ value: UInt16, into scratch: inout MutableSpan<UInt8>, at p: Int) {
    scratch[p] = UInt8(truncatingIfNeeded: value)
    scratch[p &+ 1] = UInt8(truncatingIfNeeded: value &>> 8)
}

func storeWord(_ value: UInt32, into scratch: inout MutableSpan<UInt8>, at p: Int) {
    storeHalf(UInt16(truncatingIfNeeded: value), into: &scratch, at: p)
    storeHalf(UInt16(truncatingIfNeeded: value &>> 16), into: &scratch, at: p &+ 2)
}

func boundaryHalf(_ variant: Int) -> UInt16 {
    switch variant {
    case 0: return 0
    case 1: return 2
    case 2: return 4
    case 3: return 5
    case 4: return 0x7FFF
    case 5: return 0xFFFE
    default: return 0xFFFF
    }
}

/// Boundary values of counts, references and soffsets at position `p`.
func boundaryWord(_ variant: Int, at p: Int, length n: Int) -> UInt32 {
    let room = UInt32(truncatingIfNeeded: n &- p)
    switch variant {
    case 0: return 0
    case 1: return 1
    case 2: return 4
    case 3: return room          // a reference just past the end
    case 4: return room &- 4     // the last word
    case 5: return 0x7FFF_FFFF
    case 6: return 0x8000_0000
    case 7: return 0xFFFF_FFFF
    case 8: return 0xFFFF_FFFC   // −4
    default: return UInt32(truncatingIfNeeded: p)  // a soffset to the start
    }
}

/// xorshift32: the same sequence everywhere, no division.
struct Random {
    var state: UInt32

    init(seed: UInt32) { state = seed }

    mutating func next() -> UInt32 {
        state ^= state &<< 13
        state ^= state &>> 17
        state ^= state &<< 5
        return state
    }

    /// Uniform in `0 ..< bound` (`bound ≥ 1`), by rejection.
    mutating func below(_ bound: Int) -> Int {
        var mask = 1
        while mask < bound { mask = mask &<< 1 }
        while true {
            let value = Int(truncatingIfNeeded: next() &>> 8) & (mask &- 1)
            if value < bound { return value }
        }
    }
}
