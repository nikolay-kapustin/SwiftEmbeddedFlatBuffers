// `verifyRoot` on its own, for the board image: the message is built once
// into static memory, so the measured stack and cycles are the verifier's
// and not the builder's (decision Q20).

import FlatBuffersCore
import TelemetryBindings

/// Builds the probe's Telemetry message at the end of `storage`, moves it to
/// the start and returns its size, or 0 on failure.
@_cdecl("fb_bench_build")
public func fbBenchBuild(_ storage: UnsafeMutablePointer<UInt8>, _ capacity: UInt32) -> UInt32 {
    let size: Int
    do throws(FlatBufferError) {
        var builder = try FlatBufferBuilder<25>(MutableSpan(_unsafeStart: storage, count: Int(capacity)))
        try buildTelemetry(&builder)
        size = try builder.finishedBytes().count
    } catch {
        return 0
    }
    let start = Int(capacity) &- size
    var i = 0
    while i < size {
        storage[i] = storage[start &+ i]
        i &+= 1
    }
    return UInt32(size)
}

/// One full verification; returns the number of objects visited, 0 on error.
@_cdecl("fb_bench_verify")
public func fbBenchVerify(_ bytes: UnsafePointer<UInt8>, _ count: UInt32) -> UInt32 {
    do throws(FlatBufferError) {
        let summary = try Frame.verify(
            Span(_unsafeStart: bytes, count: Int(count)),
            limits: VerificationLimits(maxDepth: 8, maxObjects: 64, maxBytes: 4096))
        return UInt32(summary.objects)
    } catch {
        return 0
    }
}
