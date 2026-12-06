// A library of authored content files: an `index.json` beside the
// `.tactilepattern` and `.tactiletrigger` files it lists. The repository
// ships one in `Samples/Library/`; Tactile Lab browses it. Format:
// docs/Formats.md, "Pattern libraries".

public import Foundation
public import TactileCore

/// The index of a content library (`index.json`, format `"tactile.library"`).
public struct HapticLibraryIndex: Sendable, Hashable, Codable {
    public static let fileName = "index.json"
    public static let formatName = "tactile.library"
    public static let currentSchemaVersion = 1

    /// What an entry's file holds.
    public enum Kind: String, Sendable, Hashable, Codable, CaseIterable {
        case pattern, trigger
    }

    public struct Entry: Sendable, Hashable, Codable, Identifiable {
        /// Unique within the library (for a trigger document, the document's id).
        public var id: String
        public var title: String
        /// Grouping shown in browsers (`weapons`, `footsteps`, `vehicles`,
        /// `impacts`, `ui`, `environment` in the shipped library).
        public var category: String
        public var kind: Kind
        /// Path relative to the index's folder.
        public var file: String
        public var tags: [String]
        public var summary: String

        public init(id: String, title: String, category: String, kind: Kind, file: String, tags: [String] = [], summary: String = "") {
            self.id = id
            self.title = title
            self.category = category
            self.kind = kind
            self.file = file
            self.tags = tags
            self.summary = summary
        }

        /// True when `query` (case and diacritic insensitive, every word) matches
        /// the title, category, tags or summary. An empty query matches.
        public func matches(_ query: String) -> Bool {
            let words = query.split(whereSeparator: \.isWhitespace)
            guard !words.isEmpty else { return true }
            let haystack = ([title, category, summary, id] + tags).joined(separator: " ")
            return words.allSatisfy { haystack.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }

    public enum Failure: Error, Sendable, Equatable {
        case unsupportedSchemaVersion(Int)
        case wrongFormat(String)
    }

    public var schemaVersion: Int
    public var name: String
    public var entries: [Entry]

    public init(name: String, entries: [Entry]) {
        schemaVersion = Self.currentSchemaVersion
        self.name = name
        self.entries = entries
    }

    /// Categories in first-appearance order.
    public var categories: [String] {
        var seen = Set<String>()
        return entries.map(\.category).filter { seen.insert($0).inserted }
    }

    private enum CodingKeys: String, CodingKey { case format, schemaVersion, name, entries }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let f = try c.decodeIfPresent(String.self, forKey: .format), f != Self.formatName { throw Failure.wrongFormat(f) }
        let v = try c.decode(Int.self, forKey: .schemaVersion)
        guard v <= Self.currentSchemaVersion else { throw Failure.unsupportedSchemaVersion(v) }
        schemaVersion = v
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Library"
        entries = try c.decodeIfPresent([Entry].self, forKey: .entries) ?? []
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(Self.formatName, forKey: .format)
        try c.encode(schemaVersion, forKey: .schemaVersion)
        try c.encode(name, forKey: .name)
        try c.encode(entries, forKey: .entries)
    }

    public func encoded() throws -> Data { try ContentJSON.encode(self) }
    public init(data: Data) throws { self = try ContentJSON.decode(HapticLibraryIndex.self, from: data) }

    /// Reads `index.json` from a library folder.
    public init(directory: URL) throws {
        try self.init(data: Data(contentsOf: directory.appendingPathComponent(Self.fileName)))
    }

    public func url(of entry: Entry, in directory: URL) -> URL { directory.appendingPathComponent(entry.file) }

    /// Problems with the library in `directory`: duplicate ids, missing or
    /// unreadable files, and trigger documents that do not validate. Empty
    /// when the library is sound.
    public func problems(in directory: URL) -> [String] {
        var out: [String] = []
        var ids = Set<String>()
        for e in entries {
            if !ids.insert(e.id).inserted { out.append("duplicate id \(e.id)") }
            let url = url(of: e, in: directory)
            do {
                switch e.kind {
                case .pattern:
                    let p = try HapticPattern(contentsOf: url)
                    if p.tracks.allSatisfy({ $0.events.isEmpty }) { out.append("\(e.file): no events") }
                case .trigger:
                    let d = try TriggerDocument(contentsOf: url)
                    out += d.validate().map { "\(e.file): \($0)" }
                    for entry in d.effects where (try? entry.spec.effect()) == nil { out.append("\(e.file): \(entry.id) does not build") }
                }
            } catch {
                out.append("\(e.file): \(error)")
            }
        }
        return out
    }
}
