// Full schema verification of an untrusted message (specification §3.4,
// "two levels of checking"; RuntimeContract §2 row 5 and §3).
//
// The core owns the traversal: an explicit stack of fixed capacity
// (`InlineArray<D, VerificationFrame>`, no recursion) and the budgets for
// depth, objects and bytes. The schema is static data the generator emits
// as two `switch` functions: which fields a table type has, and which table
// type a union tag names. No closures, no existentials, no allocation.

/// How one known field of a table is checked. Made by the generated schema
/// with the static constructors; `slot` is the field ID in the schema.
@frozen
public struct FieldRule: Sendable, BitwiseCopyable {
    @usableFromInline
    enum Kind: UInt8, Sendable, BitwiseCopyable {
        case scalar, structure, string, table
        case scalarVector, structVector, stringVector, tableVector
        case union, unionVector
    }

    @usableFromInline let kind: Kind
    @usableFromInline let slot: Int
    /// Value slot of a union (its `slot` is the tag slot).
    @usableFromInline let valueSlot: Int
    /// Scalar width or struct size, padding included.
    @usableFromInline let size: Int
    @usableFromInline let alignment: Int
    /// Table type of a child table or table vector, union ID of a union.
    @usableFromInline let type: Int
    @usableFromInline let required: Bool

    @inlinable
    init(_ kind: Kind, slot: Int, valueSlot: Int = 0, size: Int = 0, alignment: Int = 1,
         type: Int = 0, required: Bool = false) {
        self.kind = kind
        self.slot = slot
        self.valueSlot = valueSlot
        self.size = size
        self.alignment = alignment
        self.type = type
        self.required = required
    }

    /// A scalar or enum field of `width` bytes (1, 2, 4, 8): position, size
    /// and natural alignment. Enum values are not checked: a reader keeps
    /// unknown values raw.
    @inlinable
    public static func scalar(slot: Int, width: Int) -> FieldRule {
        FieldRule(.scalar, slot: slot, size: width, alignment: width)
    }

    /// An inline struct of `size` bytes aligned to `alignment`.
    @inlinable
    public static func structure(slot: Int, size: Int, alignment: Int, required: Bool = false) -> FieldRule {
        FieldRule(.structure, slot: slot, size: size, alignment: alignment, required: required)
    }

    /// A string: bounds, terminator and full UTF-8.
    @inlinable
    public static func string(slot: Int, required: Bool = false) -> FieldRule {
        FieldRule(.string, slot: slot, required: required)
    }

    /// A child table of table type `type` (verified in turn).
    @inlinable
    public static func table(slot: Int, type: Int, required: Bool = false) -> FieldRule {
        FieldRule(.table, slot: slot, type: type, required: required)
    }

    /// A vector of scalars or enums of `width` bytes.
    @inlinable
    public static func scalarVector(slot: Int, width: Int, required: Bool = false) -> FieldRule {
        FieldRule(.scalarVector, slot: slot, size: width, alignment: width, required: required)
    }

    /// A vector of structs of `size` bytes (padding included) aligned to `alignment`.
    @inlinable
    public static func structVector(slot: Int, size: Int, alignment: Int, required: Bool = false) -> FieldRule {
        FieldRule(.structVector, slot: slot, size: size, alignment: alignment, required: required)
    }

    /// A vector of strings: every element is checked like a string field.
    @inlinable
    public static func stringVector(slot: Int, required: Bool = false) -> FieldRule {
        FieldRule(.stringVector, slot: slot, required: required)
    }

    /// A vector of tables of table type `type`: every element is verified.
    @inlinable
    public static func tableVector(slot: Int, type: Int, required: Bool = false) -> FieldRule {
        FieldRule(.tableVector, slot: slot, type: type, required: required)
    }

    /// A union `union` with its tag in `typeSlot` and value in `valueSlot`.
    @inlinable
    public static func union(typeSlot: Int, valueSlot: Int, union: Int, required: Bool = false) -> FieldRule {
        FieldRule(.union, slot: typeSlot, valueSlot: valueSlot, type: union, required: required)
    }

    /// A union vector `[union]`: tags in `typeSlot`, values in `valueSlot`.
    @inlinable
    public static func unionVector(typeSlot: Int, valueSlot: Int, union: Int, required: Bool = false) -> FieldRule {
        FieldRule(.unionVector, slot: typeSlot, valueSlot: valueSlot, type: union, required: required)
    }
}

/// The schema side of verification, implemented by generated code as two
/// `switch` statements over numeric IDs the generator assigns.
public protocol VerificationSchema {
    /// Field number `index` (0, 1, …) of table type `type`; `nil` after the
    /// last known field. Fields a newer schema added are not listed and not
    /// checked.
    static func field(of type: Int, at index: Int) -> FieldRule?

    /// Table type of member `tag` (never 0) of union `union`; `nil` for a
    /// tag this schema does not know (its target is not interpreted).
    static func unionMember(of union: Int, tag: UInt8) -> Int?
}

/// Budgets of one verification. Every visit counts, including repeated
/// references to the same object, so a message cannot make the check
/// longer than these limits however its references are shared.
public struct VerificationLimits: Sendable, BitwiseCopyable, Equatable {
    /// Most frames on the stack at once: tables on the current path plus
    /// the vectors of tables or unions being walked. Also bounded by `D`.
    public var maxDepth: Int
    /// Most objects visited: tables, strings and vectors.
    public var maxObjects: Int
    /// Most bytes checked: table objects and vtables, strings (with length
    /// word and terminator) and vectors (with length word).
    public var maxBytes: Int

    @inlinable
    public init(maxDepth: Int, maxObjects: Int, maxBytes: Int) {
        self.maxDepth = maxDepth
        self.maxObjects = maxObjects
        self.maxBytes = maxBytes
    }
}

/// What a successful verification did.
public struct VerificationSummary: Sendable, BitwiseCopyable, Equatable {
    /// Objects visited (tables, strings, vectors), repeats included.
    public var objects: Int
    /// Bytes checked, repeats included.
    public var bytes: Int
    /// Largest number of frames on the stack.
    public var depth: Int
    /// Union values whose tag the schema does not know. Their targets were
    /// range-checked only, never interpreted: they are not verified.
    public var unknownUnionTags: Int

    @inlinable
    init() {
        objects = 0
        bytes = 0
        depth = 0
        unknownUnionTags = 0
    }
}

/// One level of the explicit verification stack (specification: `Frame`).
/// 20 bytes on every target: positions and counts are below 2³¹.
@frozen
@usableFromInline
struct VerificationFrame: BitwiseCopyable {
    @usableFromInline enum Kind: UInt8, BitwiseCopyable { case table, tableVector, unionVector }

    /// Table position, or the data start of the (value) vector.
    @usableFromInline var position: UInt32
    /// Data start of the tag vector of a union vector.
    @usableFromInline var tags: UInt32
    /// Elements of a vector frame.
    @usableFromInline var count: UInt32
    /// Next field index (table) or element index (vector).
    @usableFromInline var next: UInt32
    /// Table type, or union ID of a union vector.
    @usableFromInline var type: UInt16
    @usableFromInline var kind: Kind

    /// The fill value of an unused stack level.
    @inlinable
    init() {
        position = 0
        tags = 0
        count = 0
        next = 0
        type = 0
        kind = .table
    }

    /// The only way to make a real frame: a schema ID that does not fit
    /// `UInt16` is `verificationLimit`, never another type's ID.
    @inlinable
    init(_ kind: Kind, type: Int, position: Int, tags: Int = 0, count: Int = 0) throws(FlatBufferError) {
        guard type >= 0, type <= Int(UInt16.max) else { throw .verificationLimit }
        self.kind = kind
        self.type = UInt16(truncatingIfNeeded: type)
        self.position = UInt32(truncatingIfNeeded: position)
        self.tags = UInt32(truncatingIfNeeded: tags)
        self.count = UInt32(truncatingIfNeeded: count)
        self.next = 0
    }
}

/// Full verification against `Schema` with a stack of `D` frames.
///
/// ```swift
/// let summary = try FlatBufferVerifier<TelemetrySchema, 8>.verifyRoot(
///     bytes, rootType: TelemetrySchema.frame, identifier: telemetryIdentifier,
///     limits: VerificationLimits(maxDepth: 8, maxObjects: 256, maxBytes: 4096))
/// ```
public enum FlatBufferVerifier<Schema: VerificationSchema, let D: Int> {
    /// Checks the frame and root like `BufferReader.root`, then every known
    /// field of every reachable table, every element of every vector and
    /// every union pair, iteratively.
    ///
    /// Errors: the reading errors of the first corrupt value found,
    /// `missingRequiredField`, `invalidUnion`, and `verificationLimit` when
    /// a budget is exhausted (or `D < 1`, or a schema type or
    /// union ID outside `0 ... 65535`).
    @inlinable
    public static func verifyRoot(
        _ bytes: Span<UInt8>, rootType: Int, framing: Framing = .plain,
        identifier: FileIdentifier? = nil, limits: VerificationLimits
    ) throws(FlatBufferError) -> VerificationSummary {
        guard D >= 1 else { throw .verificationLimit }
        let root = try BufferReader(bytes).root(framing: framing, identifier: identifier)
        var run = VerificationRun(bytes: bytes, headerEnd: root.headerEnd, limits: limits,
                                  maxDepth: min(D, limits.maxDepth))
        var stack = InlineArray<D, VerificationFrame>(repeating: VerificationFrame())
        var depth = 0
        try run.push(try run.tableFrame(type: rootType, at: root.position), on: &stack, depth: &depth)

        while depth > 0 {
            let top = depth &- 1
            let frame = stack[top]
            let index = Int(frame.next)
            switch frame.kind {
            case .table:
                var next = index
                let child = try run.nextChild(of: frame, from: &next, schema: Schema.self)
                stack[top].next = UInt32(truncatingIfNeeded: next)
                if let child {
                    try run.push(child, on: &stack, depth: &depth)
                } else {
                    depth = top
                }
            case .tableVector:
                guard index < Int(frame.count) else {
                    depth = top
                    continue
                }
                stack[top].next &+= 1
                let target = try forwardTarget(in: bytes, word: Int(frame.position) &+ (index &<< 2))
                try run.push(try run.tableFrame(type: Int(frame.type), at: target), on: &stack, depth: &depth)
            case .unionVector:
                guard index < Int(frame.count) else {
                    depth = top
                    continue
                }
                stack[top].next &+= 1
                let tag = bytes[Int(frame.tags) &+ index]
                let word = Int(frame.position) &+ (index &<< 2)
                if tag == 0 {
                    guard loadLittleEndian(UInt32.self, from: bytes, at: word) == 0 else {
                        throw .invalidUnion
                    }
                    continue
                }
                let target = try unionTarget(in: bytes, word: word)
                if let member = Schema.unionMember(of: Int(frame.type), tag: tag) {
                    try run.push(try run.tableFrame(type: member, at: target), on: &stack, depth: &depth)
                } else {
                    run.summary.unknownUnionTags &+= 1
                }
            }
        }
        return run.summary
    }
}

/// Counters and checks of one verification; the stack lives in the caller.
@usableFromInline
struct VerificationRun: ~Escapable {
    @usableFromInline let bytes: Span<UInt8>
    @usableFromInline let headerEnd: Int
    @usableFromInline let limits: VerificationLimits
    @usableFromInline let maxDepth: Int
    @usableFromInline var summary = VerificationSummary()

    @inlinable
    @_lifetime(copy bytes)
    init(bytes: Span<UInt8>, headerEnd: Int, limits: VerificationLimits, maxDepth: Int) {
        self.bytes = bytes
        self.headerEnd = headerEnd
        self.limits = limits
        self.maxDepth = maxDepth
    }

    /// Counts one object of `size` bytes against the budgets.
    @inlinable
    @_lifetime(self: copy self)
    mutating func visit(_ size: Int) throws(FlatBufferError) {
        guard summary.objects < limits.maxObjects,
              size <= limits.maxBytes &- summary.bytes else { throw .verificationLimit }
        summary.objects &+= 1
        summary.bytes &+= size
    }

    /// Checks the table at `position` (header and vtable), counts it, and
    /// returns its frame.
    @inlinable
    @_lifetime(self: copy self)
    mutating func tableFrame(type: Int, at position: Int) throws(FlatBufferError) -> VerificationFrame {
        let t = try TableReader(bytes, table: position, headerEnd: headerEnd)
        try visit(t.objectLength &+ t.vtableLength)
        return try VerificationFrame(.table, type: type, position: position)
    }

    @inlinable
    @_lifetime(self: copy self)
    mutating func push<let D: Int>(
        _ frame: VerificationFrame, on stack: inout InlineArray<D, VerificationFrame>, depth: inout Int
    ) throws(FlatBufferError) {
        guard depth < maxDepth else { throw .verificationLimit }
        stack[depth] = frame
        depth &+= 1
        if depth > summary.depth { summary.depth = depth }
    }

    /// Checks a string at `q`: bounds and terminator, then the budgets,
    /// and only then every byte (UTF-8), so the walk is always paid for.
    @inlinable
    @_lifetime(self: copy self)
    mutating func checkString(at q: Int) throws(FlatBufferError) {
        let n: Int
        do {
            let view = try stringView(in: bytes, at: q)
            n = view.count
        }
        try visit(n &+ 5)
        try validateUTF8(bytes, from: q &+ 4, count: n)
    }

    /// Checks the fields of a table from index `next` on, up to the first
    /// child to walk; `nil` after the last field. One fully validated reader
    /// serves the whole run of fields (decision Q20): making one per field
    /// cost 18 % more cycles on ESP32-C6.
    @inlinable
    @_lifetime(self: copy self)
    mutating func nextChild<S: VerificationSchema>(
        of frame: VerificationFrame, from next: inout Int, schema: S.Type
    ) throws(FlatBufferError) -> VerificationFrame? {
        let t = try TableReader(bytes, table: Int(frame.position), headerEnd: headerEnd)
        while let rule = S.field(of: Int(frame.type), at: next) {
            next &+= 1
            if let child = try check(rule, in: t, schema: S.self) { return child }
        }
        return nil
    }

    /// Checks `rule` in table `t`. Returns the frame to push
    /// for a child table, a table vector or a union vector.
    @inlinable
    @_lifetime(self: copy self)
    mutating func check<S: VerificationSchema>(
        _ rule: FieldRule, in t: borrowing TableReader, schema: S.Type
    ) throws(FlatBufferError) -> VerificationFrame? {
        switch rule.kind {
        case .scalar:
            try checkPowerOfTwo(rule.size)
            _ = try t.fieldPosition(slot: rule.slot, width: rule.size, alignment: rule.alignment)
            return nil
        case .structure:
            try checkStructLayout(size: rule.size, alignment: rule.alignment)
            if try t.fieldPosition(slot: rule.slot, width: rule.size, alignment: rule.alignment) == nil,
               rule.required { throw .missingRequiredField }
            return nil
        case .union:
            return try checkUnion(rule, in: t, schema: S.self)
        case .unionVector:
            guard let vector = try t.unionVector(typeSlot: rule.slot, valueSlot: rule.valueSlot) else {
                if rule.required { throw .missingRequiredField }
                return nil
            }
            // Two vectors: tags (4 + n) and values (4 + 4n).
            try visit(4 &+ vector.count)
            try visit(4 &+ (vector.count &<< 2))
            return try VerificationFrame(.unionVector, type: rule.type, position: vector.valuesStart,
                                         tags: vector.tagsStart, count: vector.count)
        default:
            break
        }
        // Every remaining kind is a reference.
        guard let q = try t.referenceTarget(slot: rule.slot) else {
            if rule.required { throw .missingRequiredField }
            return nil
        }
        switch rule.kind {
        case .string:
            try checkString(at: q)
            return nil
        case .table:
            return try tableFrame(type: rule.type, at: q)
        case .scalarVector:
            try checkPowerOfTwo(rule.size)
            try checkVector(at: q, stride: rule.size, alignment: rule.size)
            return nil
        case .structVector:
            try checkStructLayout(size: rule.size, alignment: rule.alignment)
            try checkVector(at: q, stride: rule.size, alignment: rule.alignment)
            return nil
        case .stringVector:
            let count = try checkVector(at: q, stride: 4, alignment: 4)
            var i = 0
            while i < count {
                try checkString(at: try forwardTarget(in: bytes, word: q &+ 4 &+ (i &<< 2)))
                i &+= 1
            }
            return nil
        case .tableVector:
            let count = try checkVector(at: q, stride: 4, alignment: 4)
            return try VerificationFrame(.tableVector, type: rule.type, position: q &+ 4, count: count)
        default:
            return nil
        }
    }

    /// Checks and counts the vector at `q`; returns its count.
    @inlinable
    @_lifetime(self: copy self)
    @discardableResult
    mutating func checkVector(at q: Int, stride: Int, alignment: Int) throws(FlatBufferError) -> Int {
        let count: Int
        do {
            let v = try VectorReader<UInt8>(bytes, at: q, stride: stride, alignment: alignment,
                                            headerEnd: headerEnd)
            count = v.count
        }
        try visit(4 &+ count &* stride)  // ≤ the message length: checked by the reader
        return count
    }

    /// The union pair of `rule`: NONE, a known member (a frame to push) or
    /// an unknown tag (range-checked target, counted, not interpreted).
    @inlinable
    @_lifetime(self: copy self)
    mutating func checkUnion<S: VerificationSchema>(
        _ rule: FieldRule, in t: borrowing TableReader, schema: S.Type
    ) throws(FlatBufferError) -> VerificationFrame? {
        let tag: UInt8
        let target: Int
        do {
            guard let value = try t.union(typeSlot: rule.slot, valueSlot: rule.valueSlot) else {
                if rule.required { throw FlatBufferError.missingRequiredField }
                return nil
            }
            tag = value.tag
            target = value.position
        }
        guard let member = S.unionMember(of: rule.type, tag: tag) else {
            summary.unknownUnionTags &+= 1
            return nil
        }
        return try tableFrame(type: member, at: target)
    }
}
