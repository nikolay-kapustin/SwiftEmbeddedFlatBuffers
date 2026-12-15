// Host benchmark of the core: the Telemetry message of 536 bytes and 21
// objects, the one the ESP32-C6 run measures. Run by Scripts/benchmark.sh.
//
//   build:  every table, string and vector into a reused 640-byte storage
//   verify: FlatBufferVerifier over the whole message (D = 8)
//   read:   every field and element, strings with UTF-8 validation, folded
//           into a checksum; without a previous verification
//
// The figure is the median of 31 batches; results are checked, so the
// optimiser cannot drop the work.

import FlatBuffersCore
import TelemetryBindings

let batches = 31
let calls = 20_000

@inline(never)
func buildOnce(_ storage: inout InlineArray<640, UInt8>) throws(FlatBufferError) -> Int {
    var builder = try FlatBufferBuilder<25>(storage.mutableSpan)
    try buildTelemetry(&builder)  // Integration/Probe/TelemetryProbe.swift
    return try builder.finishedBytes().count
}

@inline(never)
func verifyOnce(_ bytes: Span<UInt8>) throws(FlatBufferError) -> Int {
    try Frame.verify(bytes, limits: VerificationLimits(maxDepth: 8, maxObjects: 64, maxBytes: 4096)).objects
}

@inline(never)
func readOnce(_ bytes: Span<UInt8>) throws(FlatBufferError) -> Int {
    var hash: UInt32 = 2_166_136_261
    try readFrame(bytes, into: &hash)  // Integration/Corpus/MutationCorpus.swift
    return Int(hash)
}

func measure(_ name: String, expected: Int, _ body: () throws -> Int) rethrows {
    let clock = ContinuousClock()
    var samples: [Double] = []
    for _ in 0 ..< batches {
        var failed = 0
        let time = try clock.measure {
            for _ in 0 ..< calls where try body() != expected { failed += 1 }
        }
        guard failed == 0 else { fatalError("\(name): wrong result") }
        samples.append(Double(time.components.attoseconds) / 1e9 / Double(calls)
                       + Double(time.components.seconds) * 1e9 / Double(calls))
    }
    samples.sort()
    func tenths(_ x: Double) -> Double { (x * 10).rounded() / 10 }
    print("\(name): median \(tenths(samples[batches / 2])) ns, min \(tenths(samples[0])), max \(tenths(samples[batches - 1]))")
}

/// A copy of the finished message; `storage` is rewritten by each build.
func makeMessage() throws(FlatBufferError) -> [UInt8] {
    var storage = InlineArray<640, UInt8>(repeating: 0)
    var builder = try FlatBufferBuilder<25>(storage.mutableSpan)
    try buildTelemetry(&builder)
    let bytes = try builder.finishedBytes()
    var copy: [UInt8] = []
    for i in bytes.indices { copy.append(bytes[i]) }
    return copy
}

func run() throws {
    let message = try makeMessage()
    let checksum = try readOnce(message.span)
    var storage = InlineArray<640, UInt8>(repeating: 0)
    print("message: \(message.count) bytes, \(try verifyOnce(message.span)) objects, checksum \(checksum)")
    try measure("build", expected: message.count) { try buildOnce(&storage) }
    try measure("verify", expected: 21) { try verifyOnce(message.span) }
    try measure("read", expected: checksum) { try readOnce(message.span) }
}

try run()
