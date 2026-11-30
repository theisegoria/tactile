// Trigger documents: a named library of adaptive-trigger effects authored in a
// tool (Tactile Lab's Trigger Designer) and loaded by a game, stored as
// `.tactiletrigger` JSON. The format is specified in docs/Formats.md.
//
// The effect's factory call (`TriggerEffectSpec`) is the source of truth. The
// writer also stores the 11 wire bytes and the sampled curve so readers that
// do not decode specs (other languages, build tools) can use the file
// directly; the Swift reader ignores both, except that an entry with bytes
// and no spec is decoded from its bytes. Foundation-free: the JSON file
// helpers are in TactileHaptics (`ContentFiles.swift`).

/// A `.tactiletrigger` document. Value type; Codable as the documented JSON.
public struct TriggerDocument: Sendable, Hashable, Codable {
    /// File extension (without the dot).
    public static let fileExtension = "tactiletrigger"
    /// Uniform type identifier apps may declare for the format.
    public static let typeIdentifier = "com.tactile.trigger"
    /// Value of the `format` field.
    public static let formatName = "tactile.trigger"
    /// Schema version written by this library. Readers accept this version and older.
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var name: String
    public var effects: [TriggerDocumentEntry]

    public init(name: String = "Untitled", effects: [TriggerDocumentEntry] = []) {
        schemaVersion = Self.currentSchemaVersion
        self.name = name
        self.effects = effects
    }

    public enum Failure: Error, Sendable, Equatable {
        /// The file was written by a newer library.
        case unsupportedSchemaVersion(Int)
        /// The `format` field names another format.
        case wrongFormat(String)
        /// No entry has this identifier.
        case notFound(String)
        /// Two entries share an identifier.
        case duplicateID(String)
        /// The entry's parameters are out of range (see `TriggerEffect.ValidationError`).
        case invalidEffect(id: String, reason: String)
    }

    /// The entry with `id`, or the first entry when `id` is nil.
    public func entry(id: String? = nil) throws(Failure) -> TriggerDocumentEntry {
        if let id {
            guard let e = effects.first(where: { $0.id == id }) else { throw .notFound(id) }
            return e
        }
        guard let first = effects.first else { throw .notFound("") }
        return first
    }

    /// The validated wire effect of the entry with `id` (or the first entry).
    public func effect(id: String? = nil) throws(Failure) -> TriggerEffect {
        let e = try entry(id: id)
        do { return try e.spec.effect() } catch { throw .invalidEffect(id: e.id, reason: "\(error)") }
    }

    /// Every problem a game would hit loading this document: duplicate
    /// identifiers and out-of-range parameters. Empty when it is valid.
    public func validate() -> [Failure] {
        var problems: [Failure] = []
        var seen = Set<String>()
        for e in effects {
            if !seen.insert(e.id).inserted { problems.append(.duplicateID(e.id)) }
            do { _ = try e.spec.effect() } catch { problems.append(.invalidEffect(id: e.id, reason: "\(error)")) }
        }
        return problems
    }

    // File helpers (`encoded()`, `init(data:)`, `write(to:)`) live in
    // TactileHaptics, which may use Foundation; TactileCore does not.

    private enum CodingKeys: String, CodingKey { case format, schemaVersion, name, effects }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let f = try c.decodeIfPresent(String.self, forKey: .format), f != Self.formatName {
            throw Failure.wrongFormat(f)
        }
        let v = try c.decode(Int.self, forKey: .schemaVersion)
        guard v <= Self.currentSchemaVersion else { throw Failure.unsupportedSchemaVersion(v) }
        schemaVersion = v
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Untitled"
        effects = try c.decodeIfPresent([TriggerDocumentEntry].self, forKey: .effects) ?? []
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(Self.formatName, forKey: .format)
        try c.encode(schemaVersion, forKey: .schemaVersion)
        try c.encode(name, forKey: .name)
        try c.encode(effects, forKey: .effects)
    }
}

/// One named effect in a `TriggerDocument`.
public struct TriggerDocumentEntry: Sendable, Hashable, Codable, Identifiable {
    /// The stable key a game looks the effect up by (e.g. `"pistol"`).
    public var id: String
    /// Display name.
    public var name: String
    /// The trigger the effect was designed for; nil when it suits either.
    public var side: TriggerSide?
    /// The factory call: the source of truth.
    public var spec: TriggerEffectSpec
    /// Free text for designers.
    public var notes: String?

    public init(id: String, name: String? = nil, side: TriggerSide? = nil, spec: TriggerEffectSpec, notes: String? = nil) {
        self.id = id
        self.name = name ?? id
        self.side = side
        self.spec = spec
        self.notes = notes
    }

    /// The curve of what the spec encodes to (also written to the file).
    public var curve: TriggerCurve { TriggerCurve(spec: spec) }

    private enum CodingKeys: String, CodingKey { case id, name, side, effect, notes, bytes, curve }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? id
        side = try c.decodeIfPresent(TriggerSide.self, forKey: .side)
        notes = try c.decodeIfPresent(String.self, forKey: .notes)
        if let s = try c.decodeIfPresent(TriggerEffectSpec.self, forKey: .effect) {
            spec = s
        } else if let bytes = try c.decodeIfPresent([UInt8].self, forKey: .bytes) {
            spec = TriggerEffectSpec(decoding: TriggerEffect(rawBytes: bytes))
        } else {
            throw DecodingError.keyNotFound(CodingKeys.effect, .init(codingPath: c.codingPath,
                                                                       debugDescription: "an entry needs `effect` or `bytes`"))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(side, forKey: .side)
        try c.encode(spec, forKey: .effect)
        try c.encodeIfPresent(notes, forKey: .notes)
        // Derived, for readers that do not decode specs; ignored when reading.
        let effect = (try? spec.effect()) ?? .off
        try c.encode(effect.bytes, forKey: .bytes)
        try c.encode(CurveSummary(curve), forKey: .curve)
    }

    /// The `curve` object written beside each entry.
    struct CurveSummary: Codable {
        var zoneResistance: [Double]
        var zoneAmplitude: [Double]
        var frequencyHz: Double
        var releasePosition: Double?

        init(_ c: TriggerCurve) {
            func round3(_ x: Double) -> Double { (x * 1000).rounded() / 1000 }
            zoneResistance = c.zoneResistance.map(round3)
            zoneAmplitude = c.zoneAmplitude.map(round3)
            frequencyHz = c.frequency
            releasePosition = c.releasePosition.map(round3)
        }
    }
}
