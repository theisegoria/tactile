// P0-2: every shipped sample loads through Tactile's parsers, and a damaged
// copy fails with the parser's own error.

import Foundation
import Testing
import TactileCore
import TactileHaptics
@testable import HapticPreviewKit

@Suite struct ClipLoadingTests {
    private func sampleFiles() throws -> [URL] {
        var urls: [URL] = []
        for folder in [formatSamples, librarySamples] {
            let walker = try #require(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil,
                                                                     options: [.skipsHiddenFiles]))
            for case let url as URL in walker where !url.hasDirectoryPath { urls.append(url) }
        }
        return urls.sorted { $0.path < $1.path }
    }

    /// What Tactile's own parser says about `data` for a file of this kind.
    private func parserError(for url: URL, data: Data) -> String? {
        do {
            switch url.pathExtension {
            case "tactilepattern": _ = try HapticPattern(data: data)
            case "tactiletrigger": _ = try TriggerDocument(data: data)
            case "tactiletiming": _ = try HapticsTimingProfile(data: data)
            default: _ = try HapticLibraryIndex(data: data)
            }
            return nil
        } catch {
            return "\(error)"
        }
    }

    @Test func everyShippedSampleLoads() throws {
        let files = try sampleFiles()
        // 3 format examples, 33 patterns, 3 trigger documents and the index.
        #expect(files.count == 40)
        var kinds: [String: Int] = [:]
        for url in files {
            let clip = try ClipLoader.load(url)
            kinds[clip.kindLabel, default: 0] += 1
            #expect(clip.sha256.count == 64)
            if case .pattern = clip.content { #expect(!ClipLoader.timeline(clip).isEmpty) }
        }
        #expect(kinds == ["Pattern": 34, "Trigger effects": 4, "Timing profile": 1, "Library": 1])
    }

    @Test func aDamagedCopyOfEverySampleFailsWithTheParsersError() throws {
        let scratch = try scratchFolder("damaged")
        defer { try? FileManager.default.removeItem(at: scratch) }
        for url in try sampleFiles() {
            let original = try Data(contentsOf: url)
            let damaged = original.prefix(original.count / 2)
            let copy = scratch.appendingPathComponent(url.lastPathComponent)
            try damaged.write(to: copy)
            let expected = try #require(parserError(for: url, data: damaged))
            #expect(throws: ClipLoadError(file: url.lastPathComponent, message: expected)) { try ClipLoader.load(copy) }
        }
    }

    @Test func rejectsWhatTactileRejectsWithItsMessages() throws {
        let scratch = try scratchFolder("rejects")
        defer { try? FileManager.default.removeItem(at: scratch) }
        func message(_ name: String, _ json: String) throws -> String {
            let url = scratch.appendingPathComponent(name)
            try Data(json.utf8).write(to: url)
            do {
                _ = try ClipLoader.load(url)
                return ""
            } catch let error as ClipLoadError {
                return error.message
            }
        }
        #expect(try message("new.tactilepattern", #"{"schemaVersion":99}"#) == "\(HapticPattern.Failure.unsupportedSchemaVersion(99))")
        #expect(try message("new.tactiletrigger", #"{"schemaVersion":7}"#) == "\(TriggerDocument.Failure.unsupportedSchemaVersion(7))")
        #expect(try message("other.tactiletrigger", #"{"format":"tactile.timing","schemaVersion":1}"#)
            == "\(TriggerDocument.Failure.wrongFormat("tactile.timing"))")
        #expect(try message("index.json", #"{"format":"tactile.trigger","schemaVersion":1}"#)
            == "\(HapticLibraryIndex.Failure.wrongFormat("tactile.trigger"))")
        let invalid = try message("bad.tactiletrigger",
                                  #"{"schemaVersion":1,"effects":[{"id":"x","effect":{"type":"weapon","start":9,"end":3,"strength":8}}]}"#)
        #expect(invalid.hasPrefix("invalidEffect(id: \"x\""))
        let duplicate = try message("twice.tactiletrigger",
                                    #"{"schemaVersion":1,"effects":[{"id":"x","effect":{"type":"off"}},{"id":"x","effect":{"type":"off"}}]}"#)
        #expect(duplicate == "\(TriggerDocument.Failure.duplicateID("x"))")
        #expect(try message("notes.txt", "hello").contains("not a Tactile pattern"))
    }

    @Test func loadsTheLibraryInIndexOrder() throws {
        let (index, clips) = try ClipLoader.loadLibrary(at: librarySamples)
        #expect(index.entries.count == 36 && clips.count == 36)
        #expect(clips.map(\.id) == index.entries.map(\.file))
        #expect(index.problems(in: librarySamples).isEmpty)
    }

    @Test func readsARawDriveAsTwoChannels() throws {
        let scratch = try scratchFolder("drive")
        defer { try? FileManager.default.removeItem(at: scratch) }
        let url = scratch.appendingPathComponent("A.s8")
        try Data([127, 0, 0, 0x81, 64, 0xC0].map { UInt8($0) }).write(to: url)
        let clip = try ClipLoader.load(url)
        guard case let .drive(preview) = clip.content else {
            Issue.record("not a drive")
            return
        }
        #expect(preview.left == [1, 0, 64.0 / 127] && preview.right == [0, -1, -64.0 / 127])
        #expect(clip.playbackModes == [.rendered])
        // The drive survives Tactile's own quantizer unchanged.
        #expect(preview.quantized().left == [127, 0, 64] && preview.quantized().right == [0, -127, -64])

        try Data([1, 2, 3]).write(to: url)
        #expect(throws: ClipLoadError(file: "A.s8", message: "a stereo drive needs an even number of bytes, found 3")) {
            try ClipLoader.load(url)
        }
        try Data().write(to: url)
        #expect(throws: ClipLoadError(file: "A.s8", message: "the drive file is empty")) { try ClipLoader.load(url) }
    }

    @Test func aSampledClipNeedsItsAudioBesideIt() throws {
        let scratch = try scratchFolder("sampled")
        defer { try? FileManager.default.removeItem(at: scratch) }
        let pattern = HapticPattern(name: "Baked", tracks: [
            HapticPatternTrack(id: "t", name: "Clip", events: [HapticPatternEvent(id: "a", time: 0, .audio(HapticAudioClip(path: "baked.wav")))]),
        ])
        let url = scratch.appendingPathComponent("baked.tactilepattern")
        try pattern.write(to: url)
        do {
            _ = try ClipLoader.load(url)
            Issue.record("loaded without its audio")
        } catch let error as ClipLoadError {
            #expect(error.message.hasPrefix("unreadableClip(path: \"baked.wav\""))
        }
        try actuatorWAV(sineDrive(seconds: 0.2, leftHz: 100, rightHz: 100, amplitude: 0.5))
            .write(to: scratch.appendingPathComponent("baked.wav"))
        let clip = try ClipLoader.load(url)
        #expect(clip.playbackModes == [.rendered] && clip.kindLabel == "Sampled clip")

        // A clip outside the pattern's folder is refused, as is damaged audio.
        let outside = HapticPattern(name: "Out", tracks: [
            HapticPatternTrack(id: "t", name: "Clip", events: [HapticPatternEvent(id: "a", time: 0, .audio(HapticAudioClip(path: "../baked.wav")))]),
        ])
        let outsideURL = scratch.appendingPathComponent("out.tactilepattern")
        try outside.write(to: outsideURL)
        #expect(throws: ClipLoadError.self) { try ClipLoader.load(outsideURL) }
        try Data("RIFFnope".utf8).write(to: scratch.appendingPathComponent("baked.wav"))
        #expect(throws: ClipLoadError.self) { try ClipLoader.load(url) }
    }

    @Test func showsTheExamplePatternsTimeline() throws {
        let clip = try ClipLoader.load(formatSamples.appendingPathComponent("example.tactilepattern"))
        let rows = ClipLoader.timeline(clip)
        #expect(rows.first?.label == "Click 80% at 230 Hz" && rows.first?.lane == "right")
        #expect(rows.contains { $0.lane == "R2" && $0.label == "Trigger weapon" && $0.time == 0 })
        #expect(rows.contains { $0.label == "Texture 40%, 50 grains/s" && $0.time == 0.3 && $0.duration == 0.25 })
    }
}
