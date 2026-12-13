// A small reader for zipped library folders sent to the phone. It reads
// stored and deflated entries from the central directory and nothing else:
// no encryption, no ZIP64, no multi-part archives. Sizes are bounded so a
// hostile archive cannot fill the phone.

public import Foundation
import Compression

public struct ZipArchive: Sendable {
    public struct Entry: Sendable, Hashable {
        public var path: String
        public var isDirectory: Bool
        var method: UInt16
        var compressedSize: Int
        var uncompressedSize: Int
        var localHeaderOffset: Int
    }

    public enum Failure: Error, Sendable, Equatable, CustomStringConvertible {
        case notAZip
        case unsupported(String)
        case unsafePath(String)
        case tooLarge
        case corrupt(String)

        public var description: String {
            switch self {
            case .notAZip: "This is not a zip archive."
            case let .unsupported(what): "This zip archive uses \(what), which is not supported."
            case let .unsafePath(path): "The archive names a file outside itself: \(path)"
            case .tooLarge: "The archive is too large to open on the phone."
            case let .corrupt(path): "The archive is damaged at \(path)."
            }
        }
    }

    public static let maximumEntries = 2000
    public static let maximumTotalBytes = 64 << 20

    public let entries: [Entry]
    private let data: Data

    public init(data: Data) throws {
        self.data = data
        let bytes = [UInt8](data)
        func u16(_ at: Int) -> Int { Int(bytes[at]) | Int(bytes[at + 1]) << 8 }
        func u32(_ at: Int) -> Int { u16(at) | u16(at + 2) << 16 }
        // End of central directory: 22 bytes plus a comment of up to 65,535.
        guard bytes.count >= 22 else { throw Failure.notAZip }
        var end = bytes.count - 22
        let lowest = max(0, bytes.count - 22 - 65_535)
        while end >= lowest, !(bytes[end] == 0x50 && bytes[end + 1] == 0x4B && bytes[end + 2] == 0x05 && bytes[end + 3] == 0x06) {
            end -= 1
        }
        guard end >= lowest else { throw Failure.notAZip }
        let count = u16(end + 10), size = u32(end + 12), offset = u32(end + 16)
        guard count != 0xFFFF, offset != 0xFFFF_FFFF else { throw Failure.unsupported("ZIP64") }
        guard count <= Self.maximumEntries else { throw Failure.tooLarge }
        guard offset + size <= bytes.count else { throw Failure.corrupt("the directory") }
        var found: [Entry] = []
        var cursor = offset
        var total = 0
        for _ in 0..<count {
            guard cursor + 46 <= bytes.count, u32(cursor) == 0x0201_4B50 else { throw Failure.corrupt("the directory") }
            let flags = u16(cursor + 8), method = u16(cursor + 10)
            let compressed = u32(cursor + 20), uncompressed = u32(cursor + 24)
            let nameLength = u16(cursor + 28), extraLength = u16(cursor + 30), commentLength = u16(cursor + 32)
            let local = u32(cursor + 42)
            guard cursor + 46 + nameLength <= bytes.count else { throw Failure.corrupt("the directory") }
            let path = String(decoding: bytes[(cursor + 46)..<(cursor + 46 + nameLength)], as: UTF8.self)
            cursor += 46 + nameLength + extraLength + commentLength
            guard flags & 1 == 0 else { throw Failure.unsupported("encryption") }
            guard method == 0 || method == 8 else { throw Failure.unsupported("compression method \(method)") }
            let isDirectory = path.hasSuffix("/")
            let trimmed = isDirectory ? String(path.dropLast()) : path
            // Finder adds resource-fork entries; they are not part of the library.
            if trimmed.hasPrefix("__MACOSX/") || trimmed.split(separator: "/").last?.hasPrefix("._") == true { continue }
            let parts = trimmed.split(separator: "/", omittingEmptySubsequences: false)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("/"), !trimmed.contains("\\"),
                  parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { throw Failure.unsafePath(path) }
            total += uncompressed
            guard total <= Self.maximumTotalBytes else { throw Failure.tooLarge }
            found.append(Entry(path: trimmed, isDirectory: isDirectory, method: UInt16(method), compressedSize: compressed,
                               uncompressedSize: uncompressed, localHeaderOffset: local))
        }
        entries = found
    }

    /// The bytes of one entry.
    public func contents(of entry: Entry) throws -> Data {
        guard !entry.isDirectory else { return Data() }
        let bytes = [UInt8](data)
        let header = entry.localHeaderOffset
        guard header + 30 <= bytes.count, bytes[header] == 0x50, bytes[header + 1] == 0x4B, bytes[header + 2] == 0x03,
              bytes[header + 3] == 0x04 else { throw Failure.corrupt(entry.path) }
        let nameLength = Int(bytes[header + 26]) | Int(bytes[header + 27]) << 8
        let extraLength = Int(bytes[header + 28]) | Int(bytes[header + 29]) << 8
        let start = header + 30 + nameLength + extraLength
        guard start + entry.compressedSize <= bytes.count else { throw Failure.corrupt(entry.path) }
        let payload = Array(bytes[start..<(start + entry.compressedSize)])
        if entry.method == 0 {
            guard entry.compressedSize == entry.uncompressedSize else { throw Failure.corrupt(entry.path) }
            return Data(payload)
        }
        guard entry.uncompressedSize > 0 else { return Data() }
        var output = [UInt8](repeating: 0, count: entry.uncompressedSize)
        let written = compression_decode_buffer(&output, output.count, payload, payload.count, nil, COMPRESSION_ZLIB)
        guard written == entry.uncompressedSize else { throw Failure.corrupt(entry.path) }
        return Data(output)
    }

    /// Writes every entry under `folder`, which is created.
    public func extract(to folder: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        ClipStore.protect(folder)
        for entry in entries {
            let target = folder.appendingPathComponent(entry.path)
            if entry.isDirectory {
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
            } else {
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try ClipStore.write(try contents(of: entry), to: target)
            }
        }
    }
}
