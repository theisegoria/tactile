// P1-2, the phone's half without the network: a clip handed over as bytes
// plays exactly as the same clip opened locally. The loopback test over the
// shared CompanionLink package is not here because that package is not in
// this repository yet.

import Foundation
import Testing
import TactileCore
import TactileHaptics
@testable import HapticPreviewKit

@MainActor
@Suite struct RemotePlayTests {
    @Test func aClipFromTheMacLogsTheSameEventsAsALocalPlay() async throws {
        let scratch = try scratchFolder("remote")
        defer { try? FileManager.default.removeItem(at: scratch) }
        let source = formatSamples.appendingPathComponent("example.tactilepattern")

        let localOutput = RecordingControllerOutput()
        let local = PreviewPlayer(output: localOutput, sleep: instantSleep)
        try local.play(try ClipLoader.load(source), mode: .native)
        await local.timelineTask?.value

        let remoteOutput = RecordingControllerOutput()
        let player = PreviewPlayer(output: remoteOutput, sleep: instantSleep)
        let handler = RemotePlayHandler(store: ClipStore(root: scratch), player: player)
        var announced: [String] = []
        handler.onPlayed = { clip, _ in announced.append(clip.id) }
        guard case let .played(clip, report) = try handler.play(files: [("example.tactilepattern", try Data(contentsOf: source))]) else {
            Issue.record("did not play")
            return
        }
        await player.timelineTask?.value
        #expect(remoteOutput.calls.map(\.call) == localOutput.calls.map(\.call))
        #expect(!remoteOutput.calls.isEmpty && report.mode == .native)
        #expect(clip.id == "From Mac/example.tactilepattern" && announced == [clip.id])
        // The clip is kept and shows up with the clips sent from the Mac.
        #expect(ClipStore(root: scratch).clips(in: scratch.appendingPathComponent("From Mac")).clips.map(\.name) == ["example"])
    }

    @Test func aSampledClipArrivesWithItsAudio() async throws {
        let scratch = try scratchFolder("remote-sampled")
        defer { try? FileManager.default.removeItem(at: scratch) }
        let pattern = HapticPattern(name: "Press", tracks: [HapticPatternTrack(id: "t", name: "Clip", events: [
            HapticPatternEvent(id: "a", time: 0, .audio(HapticAudioClip(path: "press.wav"))),
        ])])
        let output = RecordingControllerOutput()
        let handler = RemotePlayHandler(store: ClipStore(root: scratch), player: PreviewPlayer(output: output, sleep: instantSleep))
        let wav = actuatorWAV(sineDrive(seconds: 0.2, leftHz: 100, rightHz: 100, amplitude: 0.5))
        guard case let .played(_, report) = try handler.play(files: [("press.tactilepattern", try pattern.encoded()), ("press.wav", wav)]) else {
            Issue.record("did not play")
            return
        }
        #expect(report.mode == .rendered && output.hapticEvents(.leftHandle).count == 1)
    }

    @Test func aTriggerDocumentSetsItsFirstEffect() throws {
        let scratch = try scratchFolder("remote-trigger")
        defer { try? FileManager.default.removeItem(at: scratch) }
        let output = RecordingControllerOutput()
        let handler = RemotePlayHandler(store: ClipStore(root: scratch), player: PreviewPlayer(output: output))
        let data = try Data(contentsOf: formatSamples.appendingPathComponent("example.tactiletrigger"))
        guard case let .trigger(_, side, mapping) = try handler.play(files: [("example.tactiletrigger", data)]) else {
            Issue.record("did not set a trigger")
            return
        }
        #expect(side == .right && mapping.command != nil)
        #expect(output.triggerCommands(.right) == [.weapon(startPosition: 2.0 / 9, endPosition: 6.0 / 9, resistiveStrength: 0.25)])
    }

    @Test func unsafeNamesAndDamagedClipsAreRefused() throws {
        let scratch = try scratchFolder("remote-bad")
        defer { try? FileManager.default.removeItem(at: scratch) }
        let output = RecordingControllerOutput()
        let handler = RemotePlayHandler(store: ClipStore(root: scratch), player: PreviewPlayer(output: output))
        #expect(throws: ClipLoadError.self) { try handler.play(files: []) }
        #expect(throws: ClipLoadError.self) { try handler.play(files: [("../x.tactilepattern", Data("{}".utf8))]) }
        #expect(throws: ClipLoadError.self) { try handler.play(files: [(".hidden", Data())]) }
        #expect(throws: ClipLoadError.self) { try handler.play(files: [("x.tactilepattern", Data("{".utf8))]) }
        #expect(output.calls.isEmpty)
    }
}
