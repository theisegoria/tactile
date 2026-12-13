// The capture bundle every studio companion app writes: a directory with a
// `manifest.json` that names each payload file with its size and SHA-256.
// This file holds the manifest type, the writer and the validator. It uses
// Foundation and CryptoKit only, so it builds for macOS and iOS.

public import Foundation
import CryptoKit

/// Lowercase hexadecimal SHA-256, as stored in manifests and answer files.
public enum CompanionHash {
    public static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { byte in
            let digits = String(byte, radix: 16)
            return digits.count == 1 ? "0" + digits : digits
        }.joined()
    }
}

/// `manifest.json` of a capture bundle.
public struct CaptureManifest: Sendable, Hashable, Codable {
    public struct App: Sendable, Hashable, Codable {
        public var name: String
        public var version: String
        public var build: String

        public init(name: String, version: String, build: String) {
            self.name = name
            self.version = version
            self.build = build
        }
    }

    public struct Device: Sendable, Hashable, Codable {
        /// Model identifier such as `iPhone17,1`, not a marketing name.
        public var model: String
        public var systemVersion: String
        public var capabilities: [String]

        public init(model: String, systemVersion: String, capabilities: [String]) {
            self.model = model
            self.systemVersion = systemVersion
            self.capabilities = capabilities
        }
    }

    public struct Clock: Sendable, Hashable, Codable {
        public var source: String
        public var unit: String

        public init(source: String, unit: String) {
            self.source = source
            self.unit = unit
        }
    }

    public struct File: Sendable, Hashable, Codable {
        /// Path relative to the bundle folder, with `/` separators.
        public var path: String
        public var role: String
        public var bytes: Int
        /// Lowercase hexadecimal SHA-256 of the file.
        public var sha256: String

        public init(path: String, role: String, bytes: Int, sha256: String) {
            self.path = path
            self.role = role
            self.bytes = bytes
            self.sha256 = sha256
        }
    }

    public static let fileName = "manifest.json"
    /// Largest bundle an importer accepts (Studio Link's payload cap).
    public static let maximumBundleBytes = 1 << 30

    public var format: String
    public var formatVersion: Int
    public var captureId: UUID
    /// Device clock, UTC.
    public var createdAt: Date
    public var app: App
    public var device: Device
    public var clock: Clock
    public var files: [File]
    public var notes: String?

    public init(format: String, formatVersion: Int, captureId: UUID, createdAt: Date, app: App, device: Device,
                clock: Clock, files: [File], notes: String? = nil) {
        self.format = format
        self.formatVersion = formatVersion
        self.captureId = captureId
        self.createdAt = createdAt
        self.app = app
        self.device = device
        self.clock = clock
        self.files = files
        self.notes = notes
    }
}

/// Why a bundle was rejected. `description` is the message shown to the user.
public enum CaptureBundleError: Error, Sendable, Equatable, CustomStringConvertible {
    case missingManifest
    case unreadableManifest(String)
    case wrongFormat(found: String, expected: String)
    case unsupportedVersion(found: Int, maximum: Int)
    case unsafePath(String)
    case missingFile(String)
    case sizeMismatch(path: String, expected: Int, found: Int)
    case hashMismatch(path: String)
    case tooLarge(bytes: Int, maximum: Int)
    case duplicatePath(String)

    public var description: String {
        switch self {
        case .missingManifest: "The bundle has no manifest.json."
        case let .unreadableManifest(reason): "The bundle's manifest.json cannot be read: \(reason)"
        case let .wrongFormat(found, expected): "The bundle's format is \(found); expected \(expected)."
        case let .unsupportedVersion(found, maximum):
            "The bundle is format version \(found); this importer reads up to version \(maximum)."
        case let .unsafePath(path): "The bundle names a file outside itself: \(path)"
        case let .missingFile(path): "The bundle is missing \(path)."
        case let .sizeMismatch(path, expected, found): "\(path) is \(found) bytes; the manifest says \(expected)."
        case let .hashMismatch(path): "\(path) does not match its SHA-256 in the manifest."
        case let .tooLarge(bytes, maximum): "The bundle is \(bytes) bytes; the limit is \(maximum)."
        case let .duplicatePath(path): "The manifest lists \(path) twice."
        }
    }
}

/// Reading and writing capture bundles on disk.
public enum CaptureBundle {
    /// One payload file handed to `write`.
    public struct Payload: Sendable {
        public var path: String
        public var role: String
        public var data: Data

        public init(path: String, role: String, data: Data) {
            self.path = path
            self.role = role
            self.data = data
        }
    }

    /// JSON as every manifest and payload document in a bundle is written:
    /// sorted keys, pretty printed, unescaped slashes, RFC 3339 dates.
    public static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(value)
    }

    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(type, from: data)
    }

    /// True when `path` stays inside the bundle: relative, no empty, `.` or `..` parts.
    public static func isSafe(path: String) -> Bool {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\"), path != manifestName else { return false }
        return path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { part in
            !part.isEmpty && part != "." && part != ".."
        }
    }

    private static let manifestName = CaptureManifest.fileName

    /// Writes a bundle folder at `url`, which must not exist. The manifest's
    /// `files` are filled from `payloads`; `studio` is the studio-specific
    /// object stored under the `studio` key. Nothing is left behind on failure.
    public static func write<Studio: Encodable>(manifest: CaptureManifest, studio: Studio, payloads: [Payload],
                                                to url: URL, protectFiles: Bool = false) throws {
        var manifest = manifest
        var seen = Set<String>()
        var total = 0
        manifest.files = try payloads.map { payload in
            guard isSafe(path: payload.path) else { throw CaptureBundleError.unsafePath(payload.path) }
            guard seen.insert(payload.path).inserted else { throw CaptureBundleError.duplicatePath(payload.path) }
            total += payload.data.count
            return CaptureManifest.File(path: payload.path, role: payload.role, bytes: payload.data.count,
                                        sha256: CompanionHash.sha256Hex(payload.data))
        }
        guard total <= CaptureManifest.maximumBundleBytes else {
            throw CaptureBundleError.tooLarge(bytes: total, maximum: CaptureManifest.maximumBundleBytes)
        }
        let manifestData = try encode(ManifestDocument(manifest: manifest, studio: studio))
        let fm = FileManager.default
        let stage = url.deletingLastPathComponent().appendingPathComponent(".staging-" + UUID().uuidString)
        try fm.createDirectory(at: stage, withIntermediateDirectories: true)
        do {
            for payload in payloads {
                let file = stage.appendingPathComponent(payload.path)
                try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try payload.data.write(to: file, options: writingOptions(protectFiles))
            }
            try manifestData.write(to: stage.appendingPathComponent(manifestName), options: writingOptions(protectFiles))
            try fm.moveItem(at: stage, to: url)
        } catch {
            try? fm.removeItem(at: stage)
            throw error
        }
    }

    private static func writingOptions(_ protect: Bool) -> Data.WritingOptions {
        #if os(iOS)
        protect ? [.atomic, .completeFileProtection] : [.atomic]
        #else
        [.atomic]
        #endif
    }

    /// Reads and checks a bundle: the format name, the version against
    /// `maximumVersion`, every listed file's size and SHA-256, and the total
    /// size. Any failure rejects the whole bundle.
    public static func validate(at url: URL, format: String, maximumVersion: Int) throws -> CaptureManifest {
        let manifestURL = url.appendingPathComponent(manifestName)
        guard FileManager.default.fileExists(atPath: manifestURL.path) else { throw CaptureBundleError.missingManifest }
        let manifest: CaptureManifest
        do {
            manifest = try decode(CaptureManifest.self, from: Data(contentsOf: manifestURL))
        } catch {
            throw CaptureBundleError.unreadableManifest("\(error)")
        }
        guard manifest.format == format else {
            throw CaptureBundleError.wrongFormat(found: manifest.format, expected: format)
        }
        guard manifest.formatVersion <= maximumVersion else {
            throw CaptureBundleError.unsupportedVersion(found: manifest.formatVersion, maximum: maximumVersion)
        }
        var seen = Set<String>()
        var total = 0
        for file in manifest.files {
            guard isSafe(path: file.path) else { throw CaptureBundleError.unsafePath(file.path) }
            guard seen.insert(file.path).inserted else { throw CaptureBundleError.duplicatePath(file.path) }
            total += max(0, file.bytes)
            guard total <= CaptureManifest.maximumBundleBytes else {
                throw CaptureBundleError.tooLarge(bytes: total, maximum: CaptureManifest.maximumBundleBytes)
            }
            let fileURL = url.appendingPathComponent(file.path)
            guard let data = try? Data(contentsOf: fileURL) else { throw CaptureBundleError.missingFile(file.path) }
            guard data.count == file.bytes else {
                throw CaptureBundleError.sizeMismatch(path: file.path, expected: file.bytes, found: data.count)
            }
            guard CompanionHash.sha256Hex(data) == file.sha256 else { throw CaptureBundleError.hashMismatch(path: file.path) }
        }
        return manifest
    }

    /// Decodes the studio-specific object of a bundle's manifest.
    public static func studio<Studio: Decodable>(_ type: Studio.Type, at url: URL) throws -> Studio {
        let data = try Data(contentsOf: url.appendingPathComponent(manifestName))
        return try decode(StudioEnvelope<Studio>.self, from: data).studio
    }

    private struct StudioEnvelope<Studio: Decodable>: Decodable {
        var studio: Studio
    }

    /// The manifest with its `studio` object, encoded as one JSON object.
    private struct ManifestDocument<Studio: Encodable>: Encodable {
        var manifest: CaptureManifest
        var studio: Studio

        private enum CodingKeys: String, CodingKey { case studio }

        func encode(to encoder: any Encoder) throws {
            try manifest.encode(to: encoder)
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(studio, forKey: .studio)
        }
    }
}
