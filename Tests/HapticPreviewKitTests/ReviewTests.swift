// P1-1: free ratings, trigger sweeps and the `.hapticreview` bundle.

import Foundation
import Testing
import TactileCore
import CompanionFormat
@testable import HapticPreviewKit

@Suite struct ReviewTests {
    private let context = ReviewContext(app: .init(name: "Haptic Preview", version: "0.1.0", build: "1"),
                                        device: .init(model: "iPhone17,1", systemVersion: "27.0.0", capabilities: ["dualsense"]),
                                        controllerModel: "DualSense Wireless Controller", triggerGain: 0.25, hapticGain: 0.8)

    @Test func aReviewRoundTripsWithItsHashes() throws {
        let scratch = try scratchFolder("review")
        defer { try? FileManager.default.removeItem(at: scratch) }
        let clip = try ClipLoader.load(formatSamples.appendingPathComponent("example.tactilepattern"))
        var library = ReplayFixture.library()
        library.ratings.append(HapticRating(clipName: clip.name, clipSHA256: clip.sha256, mode: "rendered", player: "basic",
                                            triggerGain: 0.25, hapticGain: 0.8, controllerModel: context.controllerModel, felt: false,
                                            strength: 9, match: 0, notes: "weak on the left", ratedAt: ReplayFixture.date))
        library.sideBySide = [SideBySideEntry(row: "Haptics", clipName: clip.name, clipSHA256: clip.sha256, verdict: .onlyOneWorks,
                                              notes: "", recordedAt: ReplayFixture.date)]
        #expect(library.ratings[1].strength == 5 && library.ratings[1].match == 1)  // clamped to 1...5
        #expect(library.lastRating(clipSHA256: clip.sha256)?.notes == "weak on the left")

        let url = scratch.appendingPathComponent("Review.hapticreview")
        try ReviewBundle.write(library, context: context, captureId: ReplayFixture.captureId, createdAt: ReplayFixture.date, to: url)
        let (manifest, studio, read) = try ReviewBundle.read(url)
        #expect(read == library)
        #expect(manifest.format == "io.github.theisegoria.hapticreview" && manifest.formatVersion == 1)
        #expect(manifest.files.map(\.path) == ["ratings.json", "sweeps/sweep-01.json", "side-by-side.json"])
        #expect(manifest.files.map(\.role) == ["ratings", "trigger-sweep", "side-by-side"])
        #expect(manifest.device.model == "iPhone17,1" && manifest.clock.unit == "s")
        #expect(studio == HapticReviewStudio(controllerModel: "DualSense Wireless Controller", triggerGain: 0.25, hapticGain: 0.8,
                                             ratingCount: 2, sweepCount: 1,
                                             clipHashes: ["example": clip.sha256, "Weapon trigger": ""]))
        // Every payload's hash in the manifest is the hash of the file on disk.
        for file in manifest.files {
            #expect(CompanionHash.sha256Hex(try Data(contentsOf: url.appendingPathComponent(file.path))) == file.sha256)
        }

        // A changed payload rejects the whole bundle.
        try Data("[]".utf8).write(to: url.appendingPathComponent("ratings.json"))
        #expect(throws: CaptureBundleError.self) { try ReviewBundle.read(url) }
    }

    @Test func theStoreKeepsAndExportsTheReview() throws {
        let scratch = try scratchFolder("store")
        defer { try? FileManager.default.removeItem(at: scratch) }
        let store = ClipStore(root: scratch)
        #expect(store.loadReview().isEmpty)
        try store.saveReview(ReplayFixture.library())
        #expect(store.loadReview() == ReplayFixture.library())
        let url = try store.exportReview(ReplayFixture.library(), context: context, date: ReplayFixture.date)
        #expect(url.pathExtension == "hapticreview" && url.deletingLastPathComponent().lastPathComponent == "Exports")
        #expect(try ReviewBundle.read(url).library == ReplayFixture.library())
        // A second export on the same second gets its own name.
        let second = try store.exportReview(ReplayFixture.library(), context: context, date: ReplayFixture.date)
        #expect(second != url && store.bytesUsed() > 0)
        try store.deleteAll()
        #expect(store.loadReview().isEmpty && !FileManager.default.fileExists(atPath: url.path))
    }

    @Test func theDeviceIsNamedByItsModelIdentifier() {
        let device = DeviceDescription.current(hasDualSense: true)
        #expect(!device.model.isEmpty && !device.model.contains(" ") && device.capabilities == ["dualsense"])
        #expect(device.systemVersion.split(separator: ".").count == 3)
        #expect(DeviceDescription.current(hasDualSense: false).capabilities.isEmpty)
    }
}
