// JSON file helpers for the content documents defined in TactileCore
// (`.tactiletrigger`, `.tactiletiming`). TactileCore stays Foundation-free;
// these mirror `HapticPattern`'s helpers. Formats: docs/Formats.md.

public import Foundation
public import TactileCore

/// Encoding shared by the content documents: pretty-printed, sorted keys and
/// unescaped slashes, so a re-save of an unchanged document is byte-identical.
enum ContentJSON {
    static func encode<T: Encodable>(_ value: T) throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try e.encode(value)
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try JSONDecoder().decode(type, from: data)
    }
}

extension TriggerDocument {
    /// The document as JSON (stable: sorted keys, byte-identical on re-save).
    public func encoded() throws -> Data { try ContentJSON.encode(self) }

    /// Decodes JSON, rejecting a newer schema (`Failure.unsupportedSchemaVersion`)
    /// or another format (`Failure.wrongFormat`).
    public init(data: Data) throws { self = try ContentJSON.decode(TriggerDocument.self, from: data) }

    public init(contentsOf url: URL) throws { try self.init(data: Data(contentsOf: url)) }

    public func write(to url: URL) throws { try encoded().write(to: url, options: .atomic) }
}

extension HapticsTimingProfile {
    public func encoded() throws -> Data { try ContentJSON.encode(self) }

    public init(data: Data) throws { self = try ContentJSON.decode(HapticsTimingProfile.self, from: data) }

    public init(contentsOf url: URL) throws { try self.init(data: Data(contentsOf: url)) }

    public func write(to url: URL) throws { try encoded().write(to: url, options: .atomic) }

    /// `unmeasured(library:…)` stamped with the current time.
    public static func unmeasured(library: String, sourceSampleRate: Double = 48_000, jitterBufferFrames: Int = 64,
                                  now: Date = Date()) -> HapticsTimingProfile {
        unmeasured(library: library, sourceSampleRate: sourceSampleRate, jitterBufferFrames: jitterBufferFrames,
                   createdAt: ISO8601DateFormatter().string(from: now))
    }
}
