// Host benchmark against Google's Swift FlatBuffers: the Telemetry message of
// 536 bytes and 21 objects, the one the ESP32-C6 run measures. Run by
// Scripts/benchmark.sh; prints a Markdown table.
//
// The libraries take turns batch by batch, so a change of clock speed or load
// hits both. A figure is the median of 31 batches. Every result is checked,
// so the optimiser cannot drop the work, and both must read the same checksum
// from the same bytes.

import FlatBuffers

let batches = 31
let calls = 20_000

/// Nanoseconds per call over one batch.
func batch(_ expected: Int, _ body: () throws -> Int) rethrows -> Double {
    var failed = 0
    let time = try ContinuousClock().measure {
        for _ in 0 ..< calls where try body() != expected { failed += 1 }
    }
    guard failed == 0 else { fatalError("wrong result") }
    let parts = time.components
    return (Double(parts.seconds) * 1e9 + Double(parts.attoseconds) / 1e9) / Double(calls)
}

/// "median (min–max)" in microseconds, and the median itself.
func summary(_ samples: [Double]) -> (text: String, median: Double) {
    let sorted = samples.sorted()
    func micro(_ ns: Double) -> String {
        let hundredths = Int((ns / 10).rounded())
        return "\(hundredths / 100).\(hundredths / 10 % 10)\(hundredths % 10)"
    }
    let median = sorted[sorted.count / 2]
    return ("\(micro(median)) (\(micro(sorted[0]))–\(micro(sorted[sorted.count - 1])))", median)
}

func compare(
    _ name: String,
    _ ours: (expected: Int, body: () throws -> Int),
    _ google: (expected: Int, body: () throws -> Int)
) throws {
    _ = try batch(ours.expected, ours.body)  // warm-up
    _ = try batch(google.expected, google.body)
    var a: [Double] = []
    var b: [Double] = []
    for _ in 0 ..< batches {
        a.append(try batch(ours.expected, ours.body))
        b.append(try batch(google.expected, google.body))
    }
    let (x, y) = (summary(a), summary(b))
    print("| \(name) | \(x.text) | \(y.text) | \((y.median / x.median * 10).rounded() / 10)× |")
}

func run() throws {
    let message = try Embedded.message()
    let objects = try Embedded.verify(message.span)
    let checksum = try Embedded.read(message.span)
    var storage = InlineArray<640, UInt8>(repeating: 0)

    var buffer = ByteBuffer(bytes: message)
    var builder = FlatBufferBuilder(initialSize: 1024)
    let googleSize = Google.build(&builder)
    let u8 = try Google.verify(&buffer)
    guard Google.read(&buffer) == checksum else { fatalError("the libraries read different values") }
    var built = ByteBuffer(bytes: builder.sizedByteArray)
    guard Google.read(&built) == checksum, try Embedded.read(builder.sizedByteArray.span) == checksum else {
        fatalError("the libraries build different values")
    }

    print("Message: \(message.count) bytes (\(googleSize) when Google's library builds it), \(objects) objects.")
    print("Microseconds per call: median (min–max) of \(batches) batches of \(calls) calls.\n")
    print("| Operation | This library | Google 25.9.23 | Google / this |")
    print("|---|---:|---:|---:|")
    try compare("Verify", (objects, { try Embedded.verify(message.span) }), (u8, { try Google.verify(&buffer) }))
    try compare("Read", (checksum, { try Embedded.read(message.span) }), (checksum, { Google.read(&buffer) }))
    try compare("Build", (message.count, { try Embedded.build(&storage) }), (googleSize, { Google.build(&builder) }))
}

try run()
