// The app on its replay source: the recording output and the replayed sweep,
// through the same model the screens use. Runs in the iOS Simulator.

import Foundation
import Testing
import CompanionFormat
import HapticPreviewKit
import TactileCore
@testable import HapticPreview

@MainActor
@Suite struct AppModelTests {
    private func model() -> AppModel {
        let suite = "dev.tactile.preview.tests.\(UUID().uuidString)"
        return AppModel(arguments: ["-replay", "-skipFirstRun"], defaults: UserDefaults(suiteName: suite) ?? .standard)
    }

    @Test func theBundledLibraryAndFixtureAreInTheApp() throws {
        let model = model()
        #expect(model.isReplay && model.status.isConnected)
        #expect(model.libraryClips.count == 36 && model.libraryIndex?.categories.count == 6)
        #expect(model.loadErrors.isEmpty)
        let fixture = try #require(Bundle.main.url(forResource: "replay", withExtension: "hapticreview"))
        #expect(try ReviewBundle.read(fixture).library.sweeps.count == 1)
        // Tactile's presets and every effect of the three bundled trigger documents.
        #expect(model.triggerChoices.filter { $0.group == "Tactile presets" }.count == 6)
        #expect(model.triggerChoices.count > 6)
    }

    @Test func playingAClipReachesTheOutput() throws {
        let model = model()
        let pistol = try #require(model.libraryClips.first { $0.name == "pistol" })
        model.play(pistol, mode: .native)
        let output = try #require(model.output as? RecordingControllerOutput)
        #expect(model.lastReport?.playback?.player == .basic && model.message == nil)
        #expect(!output.hapticEvents(.leftHandle).isEmpty || !output.hapticEvents(.rightHandle).isEmpty)
        model.stopAll()
        #expect(output.calls.last?.call == .stopAll && !model.isPlaying)
    }

    @Test func aTriggerIsAppliedAtTheDefaultGainAndReadBack() async throws {
        let model = model()
        #expect(model.triggerGain == 0.25)
        await model.applyTrigger(TriggerPreset.weaponTrigger.spec, sides: [.right])
        #expect(model.triggerResults[.right]?.message == "Trigger mode: weapon, status: weaponReady")
        await model.applyTrigger(TriggerPreset.bowDraw.spec, sides: [.left])
        #expect(model.triggerResults[.left]?.wasSent == false)
    }

    @Test func aReplayedSweepIsSavedForTheReview() async throws {
        let model = model()
        model.deleteAll()
        let choice = try #require(model.triggerChoices.first { $0.id == "preset/weaponTrigger" })
        model.startSweep(choice, side: .right)
        #expect(model.isRecordingSweep)
        // The fixture lasts 1.2 s; wait for it to play through.
        try await Task.sleep(for: .milliseconds(1600))
        #expect(model.sweepSamples.count == 120)
        model.finishSweep()
        #expect(model.review.sweeps.count == 1 && model.review.sweeps[0].samples.count == 120)
        model.exportReview()
        let bundle = try #require(model.lastExportURL)
        #expect(try ReviewBundle.read(bundle).library.sweeps.count == 1)
        model.deleteAll()
        #expect(model.review.isEmpty)
    }
}
