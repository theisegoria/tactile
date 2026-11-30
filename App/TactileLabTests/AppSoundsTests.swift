import Foundation
import Testing
@testable import Tactile_Lab

/// Records what would have played. Never opens an audio device.
@MainActor final class RecordingSoundPlayer: AppSoundPlayer {
    var played: [(url: URL, volume: Float)] = []
    func play(_ url: URL, volume: Float) { played.append((url, volume)) }
}

/// A bundle-like directory holding fake cue files.
private func soundBundle(with cues: [AppSoundCue]) throws -> Bundle {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("sounds-\(UUID().uuidString).bundle")
    let sounds = root.appendingPathComponent("Sounds")
    try FileManager.default.createDirectory(at: sounds, withIntermediateDirectories: true)
    for cue in cues { try Data([0]).write(to: sounds.appendingPathComponent("\(cue.rawValue).caf")) }
    return try #require(Bundle(url: root))
}

@MainActor
@Suite struct AppSoundsTests {
    final class Clock { var now = ContinuousClock.now }

    private func make(cues: [AppSoundCue] = AppSoundCue.allCases, systemOn: Bool = true,
                      clock: Clock = Clock()) throws -> (AppSounds, RecordingSoundPlayer, UserDefaults) {
        let defaults = try #require(UserDefaults(suiteName: "AppSoundsTests-\(UUID().uuidString)"))
        let player = RecordingSoundPlayer()
        let sounds = AppSounds(player: player, defaults: defaults, bundle: try soundBundle(with: cues),
                               clock: { clock.now }, systemUISoundsEnabled: { systemOn }, defaultOutputIsController: { false })
        return (sounds, player, defaults)
    }

    @Test func everyCueResolvesToABundledFileOrIsReportedMissing() throws {
        let (all, _, _) = try make()
        for cue in AppSoundCue.allCases {
            #expect(all.url(for: cue)?.lastPathComponent == "\(cue.rawValue).caf")
        }
        #expect(all.missingCues.isEmpty)
        let (some, player, _) = try make(cues: [.error])
        #expect(Set(some.missingCues) == Set(AppSoundCue.allCases).subtracting([.error]))
        #expect(!some.play(.patternSaved))  // missing file: silent no-op
        #expect(player.played.isEmpty)
        #expect(some.play(.error))
    }

    @Test func theAppBundleIsCheckedForEveryCue() {
        // The app's own bundle may not hold the files yet (the main session adds
        // them); each cue must either resolve or be listed as missing.
        let sounds = AppSounds(player: RecordingSoundPlayer(), bundle: .main)
        for cue in AppSoundCue.allCases {
            #expect((sounds.url(for: cue) != nil) != sounds.missingCues.contains(cue))
        }
    }

    @Test func burstsAreDebouncedPerCue() throws {
        let clock = Clock()
        let (sounds, player, _) = try make(clock: clock)
        #expect(sounds.play(.exportComplete))
        clock.now = clock.now.advanced(by: .milliseconds(40))
        #expect(!sounds.play(.exportComplete))   // within 80 ms
        #expect(sounds.play(.error))             // another cue is independent
        clock.now = clock.now.advanced(by: .milliseconds(45))
        #expect(sounds.play(.exportComplete))    // 85 ms after the first
        #expect(player.played.count == 3)
    }

    @Test func settingsGatePlaybackAndVolumeIsPassedThrough() throws {
        let clock = Clock()
        let (sounds, player, defaults) = try make(clock: clock)
        #expect(sounds.isEnabled && sounds.volume == 0.6)  // defaults
        sounds.volume = 0.25
        #expect(sounds.play(.profileApplied))
        #expect(player.played.last?.volume == 0.25)
        sounds.isEnabled = false
        clock.now = clock.now.advanced(by: .seconds(1))
        #expect(!sounds.play(.profileApplied))
        #expect(defaults.bool(forKey: AppSounds.enabledKey) == false)
        sounds.volume = 0
        sounds.isEnabled = true
        #expect(!sounds.play(.profileApplied))  // zero volume is silence
        #expect(player.played.count == 1)
    }

    @Test func systemUISoundSettingIsRespectedUnlessOverridden() throws {
        let (sounds, player, _) = try make(systemOn: false)
        #expect(sounds.followsSystemSilence)
        #expect(!sounds.play(.controllerConnected))
        sounds.isEnabled = true  // an explicit choice in Settings
        #expect(!sounds.followsSystemSilence)
        #expect(sounds.play(.controllerConnected))
        #expect(player.played.count == 1)
    }

    @Test func silenceRulesHoldCuesBack() throws {
        let (sounds, player, _) = try make()
        var busy = true
        sounds.isSilenced = { busy }
        #expect(!sounds.play(.controllerDisconnected))
        busy = false
        #expect(sounds.play(.controllerDisconnected))
        sounds.defaultOutputIsController = { true }  // never out of the pad's own speaker
        #expect(!sounds.play(.error))
        #expect(player.played.count == 1)
    }

    @Test func sessionSilencesCuesWhileOutputIsActive() async throws {
        let (sounds, player, _) = try make()
        let session = LabSession(simulated: true)
        session.sounds = sounds
        await session.start()
        for _ in 0..<200 where !session.canOperate { try await Task.sleep(for: .milliseconds(5)) }
        #expect(session.canOperate)
        #expect(!session.isOutputActive)
        session.perform(.haptic(.click(), .both), name: "Click", settings: "")
        #expect(session.isOutputActive)
        #expect(!sounds.play(.exportComplete))
        session.showError(LabError.invalid("boom"))  // held back: output still active
        await session.stopAll()
        #expect(!session.isOutputActive)
        session.showError(LabError.invalid("second"))
        #expect(player.played.map { $0.url.lastPathComponent } == ["error.caf"])
        await session.shutdown()
    }
}
