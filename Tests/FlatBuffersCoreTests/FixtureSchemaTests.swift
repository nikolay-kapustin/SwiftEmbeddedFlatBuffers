import FixtureSchemas
import Testing
@testable import FlatBuffersCore

// The schemas behind the mandatory verification of every official input.

@Suite("Fixture schemas")
struct FixtureSchemaTests {
    static let inputs: [(UInt32, [UInt8])] = [
        Fixtures.telemetry, Fixtures.telemetryMinimal, Fixtures.sample, Fixtures.samplePrefixed,
        Fixtures.fieldsValues, Fixtures.fieldsEmpty, Fixtures.itemV1, Fixtures.itemV2,
        Fixtures.collections, Fixtures.collectionsPrefixed, Fixtures.envelopeV1, Fixtures.envelopeV2,
        Fixtures.unionVectorEmpty, Fixtures.unionVectorMixed, Fixtures.unionVectorAbsent,
    ].enumerated().map { (UInt32($0.offset), $0.element) }
    static let limits = VerificationLimits(maxDepth: 8, maxObjects: 64, maxBytes: 4096)

    @Test("Every official input passes full verification", arguments: inputs)
    func official(which: UInt32, bytes: [UInt8]) throws {
        let fixture = try #require(Fixture(rawValue: which))
        let summary = try fixture.verify(bytes.span, limits: Self.limits)
        #expect(summary.unknownUnionTags == 0)
        #expect(Fixture(rawValue: 15) == nil)
    }

    /// Slots the rules of one table type cover, the two of a union included.
    func slots<S: VerificationSchema>(_: S.Type, type: Int) -> [Int] {
        var found: [Int] = []
        var index = 0
        while let rule = S.field(of: type, at: index) {
            found.append(rule.slot)
            if rule.kind == .union || rule.kind == .unionVector { found.append(rule.valueSlot) }
            index += 1
        }
        return found.sorted()
    }

    /// A field missing from a schema would go unverified without any error.
    @Test("Every declared slot has exactly one rule")
    func complete() {
        #expect(slots(SampleSchema.self, type: 0) == [0])
        #expect(slots(FieldsSchema.self, type: 0) == Array(0 ..< 15))
        #expect(slots(ItemSchema<1>.self, type: 0) == [0, 1])
        #expect(slots(ItemSchema<2>.self, type: 0) == Array(0 ..< 5))
        #expect(slots(CollectionsSchema.self, type: 0) == Array(0 ..< 20))
        #expect(slots(CollectionsSchema.self, type: 1) == [0, 1])
        #expect(slots(EnvelopeSchema<1>.self, type: 0) == Array(0 ..< 5))
        #expect(slots(EnvelopeSchema<2>.self, type: 0) == Array(0 ..< 6))
        #expect(slots(EnvelopeSchema<2>.self, type: 1) == [0])
        #expect(slots(EnvelopeSchema<2>.self, type: 2) == [0, 1])
        #expect(slots(SceneSchema.self, type: 0) == Array(0 ..< 5))
        #expect(slots(SceneSchema.self, type: 1) == [0, 1])
        #expect(slots(SceneSchema.self, type: 2) == [0])
    }
}
