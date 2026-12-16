// This library's side of the comparison.

import FlatBuffersCore
import TelemetryBindings

enum Embedded {
    /// Every table, string and vector into a reused 640-byte storage.
    @inline(never)
    static func build(_ storage: inout InlineArray<640, UInt8>) throws(FlatBufferError) -> Int {
        var builder = try FlatBufferBuilder<25>(storage.mutableSpan)
        try buildTelemetry(&builder)  // Integration/Probe/TelemetryProbe.swift
        return try builder.finishedBytes().count
    }

    /// Returns the number of objects.
    @inline(never)
    static func verify(_ bytes: Span<UInt8>) throws(FlatBufferError) -> Int {
        try Frame.verify(bytes, limits: VerificationLimits(maxDepth: 8, maxObjects: 64, maxBytes: 4096)).objects
    }

    /// Every field and element folded into a checksum, strings with UTF-8
    /// validation; no verification before it.
    @inline(never)
    static func read(_ bytes: Span<UInt8>) throws(FlatBufferError) -> Int {
        var hash: UInt32 = 2_166_136_261
        try readFrame(bytes, into: &hash)  // Integration/Corpus/MutationCorpus.swift
        return Int(hash)
    }

    /// A copy of the finished message.
    static func message() throws(FlatBufferError) -> [UInt8] {
        var storage = InlineArray<640, UInt8>(repeating: 0)
        var builder = try FlatBufferBuilder<25>(storage.mutableSpan)
        try buildTelemetry(&builder)
        let bytes = try builder.finishedBytes()
        var copy: [UInt8] = []
        for i in bytes.indices { copy.append(bytes[i]) }
        return copy
    }
}
