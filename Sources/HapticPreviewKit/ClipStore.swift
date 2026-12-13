// Where Haptic Preview keeps files on the phone: imported clips, clips sent
// from a Mac, calibration pairs and answers, the review library and exported
// bundles. Everything sits in the app's Documents folder with complete file
// protection and never leaves the phone except by the owner's own share or
// link action.

public import Foundation
public import CompanionFormat

public struct ClipStore: Sendable {
    public var root: URL

    public init(root: URL) {
        self.root = root
    }

    public var imported: URL { root.appendingPathComponent("Imported", isDirectory: true) }
    public var fromMac: URL { root.appendingPathComponent("From Mac", isDirectory: true) }
    public var calibration: URL { root.appendingPathComponent("Calibration", isDirectory: true) }
    public var exports: URL { root.appendingPathComponent("Exports", isDirectory: true) }
    public var reviewFile: URL { root.appendingPathComponent("review.json") }

    /// Largest single file accepted from Files or the link.
    public static let maximumFileBytes = 64 << 20

    private func prepare(_ folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        Self.protect(folder)
    }

    static func protect(_ url: URL) {
        #if os(iOS)
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
        #endif
    }

    static func write(_ data: Data, to url: URL) throws {
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: url, options: .atomic)
        #endif
    }

    /// True for a plain file name with no path parts.
    public static func isPlainName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\\") && !name.hasPrefix(".")
    }

    // MARK: Importing

    /// Copies a file, a folder or a zipped folder into `Imported` and returns
    /// what was added. A zip keeps its folder structure.
    @discardableResult
    public func importItem(at url: URL) throws -> URL {
        try prepare(imported)
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw ClipLoadError(file: url.lastPathComponent, message: "the file is not there")
        }
        if url.pathExtension.lowercased() == "zip", !isDirectory.boolValue {
            let archive = try ZipArchive(data: Data(contentsOf: url))
            let target = unused(imported.appendingPathComponent(url.deletingPathExtension().lastPathComponent, isDirectory: true))
            try archive.extract(to: target)
            return target
        }
        let target = unused(imported.appendingPathComponent(url.lastPathComponent))
        try fm.copyItem(at: url, to: target)
        Self.protect(target)
        return target
    }

    /// Stores bytes received from a Mac under `From Mac` and returns the file.
    public func storeFromMac(name: String, data: Data) throws -> URL {
        guard Self.isPlainName(name) else { throw ClipLoadError(file: name, message: "the file name is not a plain name") }
        guard data.count <= Self.maximumFileBytes else {
            throw ClipLoadError(file: name, message: "the file is larger than \(Self.maximumFileBytes) bytes")
        }
        try prepare(fromMac)
        let target = fromMac.appendingPathComponent(name)
        try Self.write(data, to: target)
        return target
    }

    private func unused(_ url: URL) -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return url }
        let ext = url.pathExtension, base = url.deletingPathExtension().lastPathComponent
        var counter = 2
        while true {
            let name = ext.isEmpty ? "\(base) \(counter)" : "\(base) \(counter).\(ext)"
            let candidate = url.deletingLastPathComponent().appendingPathComponent(name)
            if !fm.fileExists(atPath: candidate.path) { return candidate }
            counter += 1
        }
    }

    /// Every playable file under `folder`, with ids relative to it. Files
    /// that do not load are returned as errors, not dropped.
    public func clips(in folder: URL) -> (clips: [LoadedClip], errors: [ClipLoadError]) {
        var clips: [LoadedClip] = [], errors: [ClipLoadError] = []
        let wanted = Set([ClipLoader.driveExtension, "tactilepattern", "tactiletrigger"])
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil,
                                                          options: [.skipsHiddenFiles]) else { return ([], []) }
        var urls: [URL] = []
        for case let url as URL in walker where wanted.contains(url.pathExtension.lowercased()) { urls.append(url) }
        let base = folder.standardizedFileURL.path
        for url in urls.sorted(by: { $0.path < $1.path }) {
            let path = url.standardizedFileURL.path
            let id = path.hasPrefix(base + "/") ? String(path.dropFirst(base.count + 1)) : url.lastPathComponent
            do {
                clips.append(try ClipLoader.load(url, id: folder.lastPathComponent + "/" + id))
            } catch let error as ClipLoadError {
                errors.append(error)
            } catch {
                errors.append(ClipLoadError(file: url.lastPathComponent, message: "\(error)"))
            }
        }
        return (clips, errors)
    }

    // MARK: Calibration

    /// Copies a pair folder into `Calibration/<session>/pair-NN`.
    public func importPair(from folder: URL, session: String) throws -> URL {
        let trial = try CalibrationTrial.load(folder: folder)
        let sessionFolder = calibration.appendingPathComponent(Self.safeName(session), isDirectory: true)
        try prepare(sessionFolder)
        let target = sessionFolder.appendingPathComponent(folder.lastPathComponent, isDirectory: true)
        let fm = FileManager.default
        if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        for alternative in CalibrationTrial.Alternative.allCases {
            let source = trial.clip(alternative).url
            let copy = target.appendingPathComponent(source.lastPathComponent)
            try fm.copyItem(at: source, to: copy)
            Self.protect(copy)
        }
        return target
    }

    /// Writes an answer file and returns it, ready for the share sheet.
    public func save(_ answer: CalibrationAnswer) throws -> URL {
        let folder = calibration.appendingPathComponent(Self.safeName(answer.session), isDirectory: true)
            .appendingPathComponent("Answers", isDirectory: true)
        try prepare(folder)
        let url = folder.appendingPathComponent(CalibrationAnswer.fileName(trial: answer.trial))
        try Self.write(try answer.encoded(), to: url)
        return url
    }

    static func safeName(_ name: String) -> String {
        let cleaned = name.map { $0 == "/" || $0 == "\\" || $0 == ":" ? "-" : $0 }
        let text = String(cleaned).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty || text.hasPrefix(".") ? "Session" : text
    }

    // MARK: Review library

    public func loadReview() -> ReviewLibrary {
        guard let data = try? Data(contentsOf: reviewFile),
              let library = try? CaptureBundle.decode(ReviewLibrary.self, from: data) else { return ReviewLibrary() }
        return library
    }

    public func saveReview(_ library: ReviewLibrary) throws {
        try prepare(root)
        try Self.write(try CaptureBundle.encode(library), to: reviewFile)
    }

    /// Writes the review library as a `.hapticreview` bundle under `Exports`.
    public func exportReview(_ library: ReviewLibrary, context: ReviewContext, date: Date = Date()) throws -> URL {
        try prepare(exports)
        let stamp = ISO8601DateFormatter.string(from: date, timeZone: TimeZone(identifier: "UTC") ?? .gmt,
                                                formatOptions: [.withYear, .withMonth, .withDay, .withTime])
        let url = unused(exports.appendingPathComponent("Review \(stamp).\(HapticReviewFormat.fileExtension)", isDirectory: true))
        try ReviewBundle.write(library, context: context, createdAt: date, to: url, protectFiles: true)
        return url
    }

    // MARK: Storage

    /// Bytes used under the store's root.
    public func bytesUsed() -> Int {
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total = 0
        for case let url as URL in walker {
            total += (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        }
        return total
    }

    /// Removes everything the app has stored.
    public func deleteAll() throws {
        let fm = FileManager.default
        for url in [imported, fromMac, calibration, exports, reviewFile] where fm.fileExists(atPath: url.path) {
            try fm.removeItem(at: url)
        }
    }
}

/// The phone as a capture manifest describes it.
public enum DeviceDescription {
    /// The model identifier (for example `iPhone17,1`), not a marketing name.
    public static var modelIdentifier: String {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return simulated }
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    public static func current(hasDualSense: Bool) -> CaptureManifest.Device {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return CaptureManifest.Device(
            model: modelIdentifier,
            systemVersion: "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)",
            capabilities: hasDualSense ? ["dualsense"] : [])
    }
}
