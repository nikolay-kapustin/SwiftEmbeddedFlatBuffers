// C entry point of the corrupted-message corpus for the target images.

import FlatBuffersCore
import MutationCorpus

/// Runs case (`base`, `kind`) on `count` bytes at `original`, with `scratch`
/// of the same size. Writes mutants, accepted, violations, digest and the
/// expected digest to `out`; returns 1 when the case passed.
@_cdecl("fb_corpus_run")
public func fbCorpusRun(
    _ base: UInt32, _ kind: UInt32, _ original: UnsafePointer<UInt8>,
    _ scratch: UnsafeMutablePointer<UInt8>, _ count: UInt32, _ out: UnsafeMutablePointer<UInt32>
) -> UInt32 {
    var copy = MutableSpan(_unsafeStart: scratch, count: Int(count))
    let result = runCorpus(base: Int(base), kind: Int(kind),
                           original: Span(_unsafeStart: original, count: Int(count)), scratch: &copy)
    let expected = expectedDigest(base: Int(base), kind: Int(kind))
    out[0] = result.mutants
    out[1] = result.accepted
    out[2] = result.violations
    out[3] = result.digest
    out[4] = expected
    return result.violations == 0 && result.digest == expected ? 1 : 0
}
