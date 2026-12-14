// Host-only helpers. Test code may use Array and existentials; none of it
// is linked into firmware.

@testable import FlatBuffersCore

/// Copies a borrowed span into an array for comparison.
func array(_ span: Span<UInt8>) -> [UInt8] {
    var out: [UInt8] = []
    out.reserveCapacity(span.count)
    for i in span.indices { out.append(span[i]) }
    return out
}

/// Little-endian bytes of an unsigned value of `width` bytes.
func le(_ value: UInt64, width: Int) -> [UInt8] {
    (0 ..< width).map { UInt8(truncatingIfNeeded: value >> (8 * UInt64($0))) }
}

/// One step of a scripted writer session.
enum WriterOp {
    case push(any FlatBufferScalar)
    case pushAligned(any FlatBufferScalar)
    case prep(alignment: Int, extra: Int, block: Int)
    case zeros(Int)
    case bytes([UInt8])
    case overwriteInt32(Int32, distance: Int)
    case reset
}

/// Result of a scripted writer session over guarded storage.
struct WriterRun {
    /// Published range `head ..< C`, copied.
    var written: [UInt8]
    /// Whole storage including guard bytes, copied after the session.
    var storage: [UInt8]
    /// First error, after which the script stopped.
    var error: FlatBufferError?
    /// Index of the failing op, if any.
    var failedOp: Int?
    var used: Int
    var maxAlign: Int
    /// `used` and `maxAlign` immediately before the failing op.
    var usedBeforeFailure: Int?
    var maxAlignBeforeFailure: Int?
}

private func apply<T: FlatBufferScalar>(
    _ value: T, aligned: Bool, to writer: inout BackwardWriter
) throws(FlatBufferError) {
    if aligned { try writer.pushAligned(value) } else { try writer.push(value) }
}

/// Runs `ops` on a writer whose capacity is surrounded by `guardBytes`
/// sentinel bytes on both sides of a storage pre-filled with `fill`.
func runWriter(
    capacity: Int, fill: UInt8 = 0xEE, guardBytes: Int = 8, _ ops: [WriterOp]
) -> WriterRun {
    var storage = [UInt8](repeating: fill, count: capacity + 2 * guardBytes)
    var run = WriterRun(written: [], storage: [], error: nil, used: 0, maxAlign: 0)
    do {
        var whole = storage.mutableSpan
        let inner = whole._mutatingExtracting(guardBytes ..< guardBytes + capacity)
        do throws(FlatBufferError) {
            var writer = try BackwardWriter(inner)
            for (index, op) in ops.enumerated() {
                let used = writer.used, maxAlign = writer.maxAlign
                do throws(FlatBufferError) {
                    switch op {
                    case .push(let v): try apply(v, aligned: false, to: &writer)
                    case .pushAligned(let v): try apply(v, aligned: true, to: &writer)
                    case .prep(let a, let e, let b):
                        try writer.prep(alignment: a, extra: e, blockBytes: b)
                    case .zeros(let n): try writer.pushZeros(n)
                    case .bytes(let b): try writer.pushBytes(b.span)
                    case .overwriteInt32(let v, let d): try writer.overwrite(v, atDistance: d)
                    case .reset: writer.reset()
                    }
                } catch {
                    run.error = error
                    run.failedOp = index
                    run.usedBeforeFailure = used
                    run.maxAlignBeforeFailure = maxAlign
                    break
                }
            }
            run.used = writer.used
            run.maxAlign = writer.maxAlign
            run.written = array(writer.writtenBytes())
        } catch {
            run.error = error
        }
    }
    run.storage = storage
    return run
}

/// Reference bytes of the §4.5 sample `table Sample { value:ushort; }`,
/// root Sample, identifier "TEST", value 42, no prefix.
let sampleMessage: [UInt8] = [
    0x10, 0x00, 0x00, 0x00,  // root T = 16
    0x54, 0x45, 0x53, 0x54,  // "TEST"
    0x00, 0x00,              // padding
    0x06, 0x00, 0x08, 0x00, 0x06, 0x00,  // vBytes=6, objectBytes=8, slot0=6
    0x06, 0x00, 0x00, 0x00,  // soffset: V = 16 − 6 = 10
    0x00, 0x00,              // padding
    0x2A, 0x00,              // UInt16(42) at T + 6
]

/// The §4.5 sample built with writer primitives only, following §4.2–4.5
/// step by step (the table builder itself arrives in stage 3).
var sampleOps: [WriterOp] { [
    .pushAligned(UInt16(42)),                 // field, used = 2
    .pushAligned(Int32(0)),                   // soffset placeholder, t = 8
    .pushAligned(UInt16(6)),                  // slot 0 = t − 2
    .pushAligned(UInt16(8)),                  // objectBytes = t − startUsed
    .pushAligned(UInt16(6)),                  // vBytes = 4 + 2 × 1, v = 14
    .overwriteInt32(6, distance: 8),          // s = v − t
    .prep(alignment: 4, extra: 8, block: 8),  // H = 4 + idBytes
    .bytes([0x54, 0x45, 0x53, 0x54]),          // ID, used = 20
    .push(UInt32(20 + 4 - 8)),                // root: u + 4 − d
] }
