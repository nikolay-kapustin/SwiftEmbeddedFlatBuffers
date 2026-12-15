// Verification schemas of the 15 official fixtures (Interop/fixtures), one
// source for the host tool, the Wasm exchange module and the
// corrupted-message corpus. Embedded-compatible, no heap.

import FlatBuffersCore
import TelemetryBindings

/// The fixtures; the raw value is the message number of the Wasm exchange.
public enum Fixture: UInt32, Sendable {
    case telemetry = 0
    case telemetryMinimal
    case sample
    case samplePrefixed
    case fieldsValues
    case fieldsEmpty
    case itemV1
    case itemV2
    case collections
    case collectionsPrefixed
    case envelopeV1
    case envelopeV2
    case unionVectorEmpty
    case unionVectorMixed
    case unionVectorAbsent

    public var framing: Framing {
        switch self {
        case .samplePrefixed, .collectionsPrefixed: return .sizePrefixed
        default: return .plain
        }
    }

    public var identifier: FileIdentifier {
        switch self {
        case .telemetry, .telemetryMinimal: return telemetryIdentifier
        case .sample, .samplePrefixed: return FileIdentifier(0x54, 0x45, 0x53, 0x54)            // "TEST"
        case .fieldsValues, .fieldsEmpty: return FileIdentifier(0x46, 0x4C, 0x44, 0x53)         // "FLDS"
        case .itemV1, .itemV2: return FileIdentifier(0x49, 0x54, 0x45, 0x4D)                    // "ITEM"
        case .collections, .collectionsPrefixed: return FileIdentifier(0x43, 0x4F, 0x4C, 0x4C)  // "COLL"
        case .envelopeV1, .envelopeV2: return FileIdentifier(0x45, 0x4E, 0x56, 0x4C)            // "ENVL"
        case .unionVectorEmpty, .unionVectorMixed, .unionVectorAbsent:
            return FileIdentifier(0x55, 0x56, 0x45, 0x43)                                       // "UVEC"
        }
    }

    /// Full verification of `bytes` with the schema, version and framing of
    /// this fixture.
    public func verify(
        _ bytes: Span<UInt8>, limits: VerificationLimits
    ) throws(FlatBufferError) -> VerificationSummary {
        switch self {
        case .telemetry, .telemetryMinimal: return try run(TelemetrySchema.self, bytes, limits)
        case .sample, .samplePrefixed: return try run(SampleSchema.self, bytes, limits)
        case .fieldsValues, .fieldsEmpty: return try run(FieldsSchema.self, bytes, limits)
        case .itemV1: return try run(ItemSchema<1>.self, bytes, limits)
        case .itemV2: return try run(ItemSchema<2>.self, bytes, limits)
        case .collections, .collectionsPrefixed: return try run(CollectionsSchema.self, bytes, limits)
        case .envelopeV1: return try run(EnvelopeSchema<1>.self, bytes, limits)
        case .envelopeV2: return try run(EnvelopeSchema<2>.self, bytes, limits)
        case .unionVectorEmpty, .unionVectorMixed, .unionVectorAbsent:
            return try run(SceneSchema.self, bytes, limits)
        }
    }

    // Always inlined: a metatype parameter must not reach the machine code.
    @inline(__always)
    private func run<S: VerificationSchema>(
        _: S.Type, _ bytes: Span<UInt8>, _ limits: VerificationLimits
    ) throws(FlatBufferError) -> VerificationSummary {
        try FlatBufferVerifier<S, 8>.verifyRoot(
            bytes, rootType: 0, framing: framing, identifier: identifier, limits: limits)
    }
}

// In every schema the root table is type 0.

/// Sample.fbs.
public enum SampleSchema: VerificationSchema {
    public static func field(of type: Int, at index: Int) -> FieldRule? {
        type == 0 && index == 0 ? .scalar(slot: 0, width: 2) : nil
    }

    public static func unionMember(of union: Int, tag: UInt8) -> Int? { nil }
}

/// Fields.fbs.
public enum FieldsSchema: VerificationSchema {
    public static func field(of type: Int, at index: Int) -> FieldRule? {
        guard type == 0 else { return nil }
        switch index {
        case 0, 1, 2: return .scalar(slot: index, width: 1)     // b, i8, u8
        case 3, 4, 12: return .scalar(slot: index, width: 2)    // i16, u16, maybe
        case 5, 6, 9, 11: return .scalar(slot: index, width: 4) // i32, u32, f32, seven
        case 7, 8, 10: return .scalar(slot: index, width: 8)    // i64, u64, f64
        case 13, 14: return .table(slot: index, type: 0)        // child, other
        default: return nil
        }
    }

    public static func unionMember(of union: Int, tag: UInt8) -> Int? { nil }
}

/// Evolution/ItemV1.fbs, ItemV2.fbs.
public enum ItemSchema<let Version: Int>: VerificationSchema {
    public static func field(of type: Int, at index: Int) -> FieldRule? {
        switch (type, index) {
        case (0, 0): return .scalar(slot: 0, width: 2)
        case (0, 1): return .scalar(slot: 1, width: 4)
        case (0, 2) where Version >= 2: return .scalar(slot: 2, width: 4)
        case (0, 3) where Version >= 2: return .scalar(slot: 3, width: 2)
        case (0, 4) where Version >= 2: return .table(slot: 4, type: 0)
        default: return nil
        }
    }

    public static func unionMember(of union: Int, tag: UInt8) -> Int? { nil }
}

/// Collections.fbs: 0 Collections, 1 Item.
public enum CollectionsSchema: VerificationSchema {
    public static func field(of type: Int, at index: Int) -> FieldRule? {
        if type == 1 {
            switch index {
            case 0: return .scalar(slot: 0, width: 4)
            case 1: return .string(slot: 1)
            default: return nil
            }
        }
        guard type == 0 else { return nil }
        switch index {
        case 0, 1, 2, 3, 18: return .string(slot: index)       // name, empty, nul, multi, missing
        case 4, 9: return .scalarVector(slot: index, width: 1) // u8s, bools
        case 5: return .scalarVector(slot: 5, width: 2)
        case 6, 7, 8: return .scalarVector(slot: index, width: 8)
        case 10: return .stringVector(slot: 10)
        case 11: return .tableVector(slot: 11, type: 1)
        case 12: return .structure(slot: 12, size: 12, alignment: 4)     // mixed
        case 13: return .structure(slot: 13, size: 20, alignment: 4)     // nested
        case 14: return .structure(slot: 14, size: 16, alignment: 16)    // wide
        case 15: return .structVector(slot: 15, size: 12, alignment: 4)  // points
        case 16: return .structVector(slot: 16, size: 8, alignment: 4)   // padded
        case 17: return .structVector(slot: 17, size: 16, alignment: 16) // wides
        case 19: return .scalarVector(slot: 19, width: 4)                // missing_vec
        default: return nil
        }
    }

    public static func unionMember(of union: Int, tag: UInt8) -> Int? { nil }
}

/// Evolution/EnvelopeV1.fbs, EnvelopeV2.fbs: 0 Envelope, 1 Ping, 2 Pong.
/// V1 knows tag 1 (Ping), V2 also tag 2 (Pong).
public enum EnvelopeSchema<let Version: Int>: VerificationSchema {
    public static func field(of type: Int, at index: Int) -> FieldRule? {
        switch (type, index) {
        case (0, 0): return .scalar(slot: 0, width: 1)
        case (0, 1): return .union(typeSlot: 1, valueSlot: 2, union: 0)
        case (0, 2): return .unionVector(typeSlot: 3, valueSlot: 4, union: 0)
        case (0, 3) where Version >= 2: return .scalar(slot: 5, width: 2)
        case (1, 0), (2, 0): return .scalar(slot: 0, width: 4)
        case (2, 1): return .string(slot: 1)
        default: return nil
        }
    }

    public static func unionMember(of union: Int, tag: UInt8) -> Int? {
        switch tag {
        case 1: return 1
        case 2 where Version >= 2: return 2
        default: return nil
        }
    }
}

/// UnionVector.fbs: 0 Scene, 1 Point, 2 Label; union 0 Shape.
public enum SceneSchema: VerificationSchema {
    public static func field(of type: Int, at index: Int) -> FieldRule? {
        switch (type, index) {
        case (0, 0): return .unionVector(typeSlot: 0, valueSlot: 1, union: 0)
        case (0, 1): return .union(typeSlot: 2, valueSlot: 3, union: 0)
        case (0, 2): return .scalar(slot: 4, width: 4)
        case (1, 0), (1, 1): return .scalar(slot: index, width: 4)
        case (2, 0): return .string(slot: 0)
        default: return nil
        }
    }

    public static func unionMember(of union: Int, tag: UInt8) -> Int? {
        tag == 1 || tag == 2 ? Int(tag) : nil
    }
}
