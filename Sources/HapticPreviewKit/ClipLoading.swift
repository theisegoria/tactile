// Opening the files Haptic Preview plays. Every format goes through Tactile's
// own parsers, and a file Tactile rejects is rejected here with Tactile's
// message. The formats are defined by docs/Formats.md; `.s8` is Haptic
// Composer's headerless actuator drive (interleaved signed 8-bit left/right
// at 3,000 frames per second).

public import Foundation
public import TactileCore
public import TactileHaptics
import CompanionFormat

/// A file that failed to load. `message` is the parser's own error text.
public struct ClipLoadError: Error, Sendable, Equatable, CustomStringConvertible {
    public var file: String
    public var message: String

    public init(file: String, message: String) {
        self.file = file
        self.message = message
    }

    public var description: String { "\(file): \(message)" }
}

/// One loaded file.
public struct LoadedClip: Sendable, Identifiable {
    public enum Content: Sendable {
        /// A `.tactilepattern`. `isSampled` is true when it plays an audio
        /// clip, which only the rendered mode can follow.
        case pattern(HapticPattern, isSampled: Bool)
        /// A raw `.s8` drive, already at the haptics rate.
        case drive(HapticPreview)
        case triggers(TriggerDocument)
        case library(HapticLibraryIndex)
        /// A `.tactiletiming` profile: readable, nothing to play.
        case timing(HapticsTimingProfile)
    }

    /// The file's path relative to where it was opened from; unique in a library.
    public var id: String
    public var name: String
    public var url: URL
    /// SHA-256 of the file's bytes.
    public var sha256: String
    public var content: Content

    /// Modes this clip can play in, default first.
    public var playbackModes: [PlaybackMode] {
        switch content {
        case let .pattern(_, isSampled): isSampled ? [.rendered] : [.native, .rendered]
        case .drive: [.rendered]
        case .triggers, .library, .timing: []
        }
    }

    public var kindLabel: String {
        switch content {
        case let .pattern(_, isSampled): isSampled ? "Sampled clip" : "Pattern"
        case .drive: "Actuator drive"
        case .triggers: "Trigger effects"
        case .library: "Library"
        case .timing: "Timing profile"
        }
    }
}

/// One row of a clip's event timeline.
public struct TimelineRow: Sendable, Hashable, Identifiable {
    public var id: String
    public var time: Double
    public var duration: Double
    /// `left`, `right`, `both`, `L2`, `R2` or `light`.
    public var lane: String
    public var label: String
}

public enum ClipLoader {
    public static let driveExtension = "s8"
    public static let timingExtension = "tactiletiming"
    /// Extensions the app opens directly.
    public static let extensions = [HapticPattern.fileExtension, TriggerDocument.fileExtension, driveExtension, "wav"]
    /// Longest drive file accepted: ten minutes of stereo frames.
    static let maximumDriveBytes = Int(HapticPattern.maximumDuration * HapticsFormat.sampleRate) * 2

    /// Loads one file by its extension (or name, for `index.json`).
    public static func load(_ url: URL, id: String? = nil) throws -> LoadedClip {
        let file = url.lastPathComponent
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw ClipLoadError(file: file, message: "\(error.localizedDescription)")
        }
        let content: LoadedClip.Content
        do {
            switch url.pathExtension.lowercased() {
            case HapticPattern.fileExtension:
                let pattern = try HapticPattern(data: data)
                let sampled = try checkAudioClips(of: pattern, beside: url)
                content = .pattern(pattern, isSampled: sampled)
            case TriggerDocument.fileExtension:
                let document = try TriggerDocument(data: data)
                if let problem = document.validate().first { throw problem }
                content = .triggers(document)
            case driveExtension:
                content = .drive(try drive(data))
            case timingExtension:
                content = .timing(try HapticsTimingProfile(data: data))
            case "json" where file == HapticLibraryIndex.fileName:
                content = .library(try HapticLibraryIndex(data: data))
            default:
                throw ClipLoadError(file: file, message: "not a Tactile pattern, trigger document, actuator drive or library index")
            }
        } catch var error as ClipLoadError {
            if error.file.isEmpty { error.file = file }
            throw error
        } catch {
            throw ClipLoadError(file: file, message: "\(error)")
        }
        return LoadedClip(id: id ?? file, name: url.deletingPathExtension().lastPathComponent, url: url,
                          sha256: CompanionHash.sha256Hex(data), content: content)
    }

    /// Splits a raw drive into its two channels.
    static func drive(_ data: Data) throws -> HapticPreview {
        guard !data.isEmpty else { throw ClipLoadError(file: "", message: "the drive file is empty") }
        guard data.count % 2 == 0 else {
            throw ClipLoadError(file: "", message: "a stereo drive needs an even number of bytes, found \(data.count)")
        }
        guard data.count <= maximumDriveBytes else {
            throw ClipLoadError(file: "", message: "the drive is longer than \(Int(HapticPattern.maximumDuration)) seconds")
        }
        let frames = data.count / 2
        var left = [Float](repeating: 0, count: frames)
        var right = [Float](repeating: 0, count: frames)
        data.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: Int8.self)
            for i in 0..<frames {
                left[i] = max(-1, Float(bytes[2 * i]) / 127)
                right[i] = max(-1, Float(bytes[2 * i + 1]) / 127)
            }
        }
        return HapticPreview(left: left, right: right)
    }

    /// Checks every unmuted audio event names a readable file beside the
    /// pattern. Returns true when there is at least one.
    private static func checkAudioClips(of pattern: HapticPattern, beside url: URL) throws -> Bool {
        var found = false
        let loader = clipLoader(beside: url)
        for track in pattern.tracks where !track.isMuted {
            for event in track.events {
                if case let .audio(clip) = event.action {
                    found = true
                    _ = try loader(clip)
                }
            }
        }
        return found
    }

    /// Tactile's file loader, limited to files inside the pattern's own folder.
    public static func clipLoader(beside url: URL) -> HapticClipLoader {
        let folder = url.deletingLastPathComponent()
        let inner = HapticPatternRenderer.fileClipLoader(relativeTo: folder)
        return { clip in
            let parts = clip.path.split(separator: "/", omittingEmptySubsequences: false)
            guard !clip.path.hasPrefix("/"), !parts.contains(".."), !parts.contains("") else {
                throw HapticPattern.Failure.unreadableClip(path: clip.path, reason: "the clip must sit beside the pattern")
            }
            return try inner(clip)
        }
    }

    /// The signal Tactile would send for this clip, at 3 kHz per side.
    public static func render(_ clip: LoadedClip) throws -> HapticPreview {
        switch clip.content {
        case let .pattern(pattern, _):
            do {
                return try HapticPatternRenderer.renderOffline(pattern, clipLoader: clipLoader(beside: clip.url))
            } catch {
                throw ClipLoadError(file: clip.url.lastPathComponent, message: "\(error)")
            }
        case let .drive(preview):
            return preview
        case .triggers, .library, .timing:
            throw ClipLoadError(file: clip.url.lastPathComponent, message: "this file has no haptic signal")
        }
    }

    /// Loads a library folder: its index and every entry, in index order.
    public static func loadLibrary(at folder: URL) throws -> (index: HapticLibraryIndex, clips: [LoadedClip]) {
        let indexURL = folder.appendingPathComponent(HapticLibraryIndex.fileName)
        guard case let .library(index) = try load(indexURL).content else {
            throw ClipLoadError(file: HapticLibraryIndex.fileName, message: "not a library index")
        }
        let clips = try index.entries.map { entry in
            try load(index.url(of: entry, in: folder), id: entry.file)
        }
        return (index, clips)
    }

    // MARK: Timeline

    /// The clip's events in time order, for the timeline view.
    public static func timeline(_ clip: LoadedClip) -> [TimelineRow] {
        switch clip.content {
        case let .pattern(pattern, _):
            var rows: [TimelineRow] = []
            for track in pattern.tracks where !track.isMuted {
                for event in track.events {
                    rows.append(row(for: event))
                }
            }
            return rows.sorted { ($0.time, $0.id) < ($1.time, $1.id) }
        case let .drive(preview):
            return [TimelineRow(id: "drive", time: 0, duration: preview.duration, lane: "both",
                                label: "Drive, \(preview.frameCount) frames")]
        case let .triggers(document):
            return document.effects.map { entry in
                TimelineRow(id: entry.id, time: 0, duration: 0, lane: entry.side.map { $0 == .left ? "L2" : "R2" } ?? "L2/R2",
                            label: "\(entry.name): \(entry.spec.typeName)")
            }
        case .library, .timing:
            return []
        }
    }

    private static func row(for event: HapticPatternEvent) -> TimelineRow {
        switch event.action {
        case let .effect(effect, side):
            let name: String
            switch effect {
            case let .click(intensity, frequency): name = "Click \(percent(intensity)) at \(Int(frequency)) Hz"
            case let .detent(intensity, frequency): name = "Detent \(percent(intensity)) at \(Int(frequency)) Hz"
            case let .texture(intensity, grainRate, _): name = "Texture \(percent(intensity)), \(Int(grainRate)) grains/s"
            case let .impact(intensity): name = "Impact \(percent(intensity))"
            case let .tone(intensity, frequency, _): name = "Tone \(percent(intensity)) at \(Int(frequency)) Hz"
            }
            let duration = effect.duration.isFinite ? max(0, effect.duration) : HapticPattern.maximumDuration
            return TimelineRow(id: event.id, time: event.time, duration: duration, lane: side.rawValue, label: name)
        case let .audio(clip):
            return TimelineRow(id: event.id, time: event.time, duration: max(0, (clip.trimEnd ?? clip.trimStart) - clip.trimStart),
                               lane: clip.side.rawValue, label: "Audio \(clip.path)")
        case let .rumble(rumble, duration):
            return TimelineRow(id: event.id, time: event.time, duration: duration.isFinite ? max(0, duration) : 0, lane: "both",
                               label: "Rumble left \(rumble.left), right \(rumble.right)")
        case let .trigger(side, spec):
            return TimelineRow(id: event.id, time: event.time, duration: 0, lane: side == .left ? "L2" : "R2",
                               label: "Trigger \(spec.typeName)")
        case let .lightbar(color, _):
            return TimelineRow(id: event.id, time: event.time, duration: 0, lane: "light",
                               label: "Light \(color.red), \(color.green), \(color.blue)")
        }
    }

    private static func percent(_ value: Float) -> String {
        "\(Int((min(max(value.isNaN ? 0 : value, 0), 1) * 100).rounded()))%"
    }
}
