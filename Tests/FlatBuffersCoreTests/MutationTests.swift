import Testing
@testable import FlatBuffersCore
import MutationCorpus
import TelemetryBindings

// The host run of the corrupted-message corpus; the same module runs in the
// Wasm, QEMU and ESP32-C6 images and must give the same digests.

@Suite("Corrupted messages")
struct MutationTests {
    static let bases = [Fixtures.telemetry, Fixtures.telemetryMinimal, Fixtures.unionVectorMixed,
                        Fixtures.collectionsPrefixed, Fixtures.envelopeV2, Fixtures.envelopeV2]

    @Test("Accepted by the verifier means readable; outcomes match the digest",
          arguments: 0 ..< CorpusBase.count, 0 ..< CorpusKind.count)
    func corpus(base: Int, kind: Int) {
        let original = Self.bases[base]
        var storage = [UInt8](repeating: 0xEE, count: original.count)
        var scratch = storage.mutableSpan
        let r = runCorpus(base: base, kind: kind, original: original.span, scratch: &scratch)
        #expect(r.violations == 0)
        #expect(r.mutants > 100 && r.accepted < r.mutants)
        if kind == CorpusKind.truncation {
            // Only padding after a final string can go unnoticed (3 bytes).
            // Envelope V2 ends with the Pong of the single union, a table at
            // 116 of 136 bytes: V1 does not know the tag and checks only that
            // the reference stays inside, so lengths 117...135 pass.
            #expect(r.accepted == [3, 3, 0, 0, 0, 19][base], "accepted \(r.accepted)")
        } else {
            #expect(r.accepted > 0)  // damage to values keeps a message valid
        }
        #expect(r.digest == expectedDigest(base: base, kind: kind),
                "case (\(base), \(kind)): return 0x\(String(r.digest, radix: 16)), \(r.accepted) of \(r.mutants) accepted")
    }
}
