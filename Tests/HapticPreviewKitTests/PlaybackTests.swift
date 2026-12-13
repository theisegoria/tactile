// P0-3: native and rendered playback, checked on the recording output.

import Foundation
import Testing
import TactileCore
import TactileHaptics
@testable import HapticPreviewKit

@MainActor
@Suite struct PlaybackTests {
    private func example() throws -> LoadedClip {
        try ClipLoader.load(formatSamples.appendingPathComponent("example.tactilepattern"))
    }

    /// RMS over 10 ms windows, written here without the library's code.
    private func referenceRMS(_ samples: [Float]) -> [Float] {
        stride(from: 0, to: samples.count, by: 30).map { start in
            let window = samples[start..<min(samples.count, start + 30)]
            return sqrt(window.reduce(Float(0)) { $0 + $1 * $1 } / Float(window.count))
        }
    }

    @Test func sharpnessFollowsALogScaleFrom50To400Hz() {
        #expect(HapticPlanner.sharpness(forFrequency: 50) == 0)
        #expect(HapticPlanner.sharpness(forFrequency: 400) == 1)
        #expect(closeTo(HapticPlanner.sharpness(forFrequency: 141.42136), 0.5, 1e-4))
        #expect(HapticPlanner.sharpness(forFrequency: 20) == 0 && HapticPlanner.sharpness(forFrequency: 1000) == 1)
        #expect(HapticPlanner.sharpness(forFrequency: .nan) == 0)
    }

    @Test func theExamplePatternPlaysNativelyAsTheBriefDescribes() async throws {
        let output = RecordingControllerOutput()
        let player = PreviewPlayer(output: output, sleep: instantSleep)
        player.triggerGain = 1
        let report = try player.play(try example(), mode: .native)
        await player.timelineTask?.value
        #expect(report.playback == HapticPlayback(player: .basic, splitHandles: true))

        let right = output.hapticEvents(.rightHandle), left = output.hapticEvents(.leftHandle)
        // A transient at 0.000 s: the click on the right, 0.8 at 230 Hz.
        #expect(right.first == HapticPlanEvent(kind: .transient, time: 0, intensity: 0.8,
                                               sharpness: HapticPlanner.sharpness(forFrequency: 230)))
        // One at 0.120 s: the impact on both sides, at full sharpness.
        let impact = HapticPlanEvent(kind: .transient, time: 0.12, intensity: 0.9, sharpness: 1)
        #expect(right.contains(impact) && left.contains(impact))
        // A transient train from 0.300 s lasting 0.25 s at 50 grains per second, on the left.
        let train = left.filter { $0.kind == .transient && $0.time >= 0.3 }
        #expect(train.count == 13)
        for (index, grain) in train.enumerated() {
            #expect(closeTo(grain.time, 0.3 + Double(index) / 50) && grain.intensity == 0.4)
        }
        #expect(closeTo(train[12].time, 0.54) && train[12].time < 0.3 + 0.25)
        #expect(!right.contains { $0.kind == .transient && $0.time >= 0.3 })
        // The rumble event: continuous on each side with intensity left/255 and right/255.
        let leftRumble = try #require(left.first { $0.kind == .continuous })
        let rightRumble = try #require(right.first { $0.kind == .continuous })
        #expect(leftRumble.time == 0.12 && closeTo(leftRumble.duration, 0.1) && closeTo(leftRumble.intensity, 160.0 / 255))
        #expect(rightRumble.time == 0.12 && closeTo(rightRumble.duration, 0.1) && closeTo(rightRumble.intensity, 40.0 / 255))
        #expect(closeTo(report.duration, 0.54))

        // All haptic events are scheduled by one call; the trigger and light changes follow on the clip's clock.
        #expect(output.calls.filter { if case .playHaptics = $0.call { true } else { false } }.count == 1)
        #expect(output.triggerCommands(.right).first == .weapon(startPosition: 2.0 / 9, endPosition: 6.0 / 9, resistiveStrength: 1))
        #expect(output.triggerCommands(.right).last == .off)
        #expect(output.calls.contains { if case .light = $0.call { true } else { false } })
        #expect(!player.isPlaying)
    }

    @Test func hapticGainScalesNativeIntensity() throws {
        guard case let .pattern(pattern, _) = try example().content else { return }
        let plan = HapticPlanner.native(pattern, gain: 0.5)
        #expect(plan.right.events.first?.intensity == 0.4)
        #expect(plan.combined.events.count == 16)  // click, impact, 13 grains and the stronger rumble side
    }

    @Test func aRenderedClipsIntensityCurveIsTheRMSEnvelope() async throws {
        let clip = try example()
        let output = RecordingControllerOutput()
        let player = PreviewPlayer(output: output, sleep: instantSleep)
        try player.play(clip, mode: .rendered)
        await player.timelineTask?.value

        let preview = try ClipLoader.render(clip)
        for (locality, samples) in [(HapticLocality.leftHandle, preview.left), (.rightHandle, preview.right)] {
            let events = output.hapticEvents(locality)
            #expect(events == [HapticPlanEvent(kind: .continuous, time: 0, duration: preview.duration, intensity: 1, sharpness: 0)])
            let curves = output.calls.compactMap { entry -> HapticPlanCurve? in
                if case let .hapticCurve(l, curve) = entry.call, l == locality { return curve }
                return nil
            }
            let intensity = try #require(curves.first { $0.parameter == .intensity })
            let reference = referenceRMS(samples)
            #expect(intensity.points.count == reference.count + 1)
            for (index, expected) in reference.enumerated() {
                #expect(closeTo(intensity.points[index].time, Double(index) * 0.010))
                #expect(abs(intensity.points[index].value - expected) <= 0.01)
            }
            #expect(intensity.points.last?.value == 0 && closeTo(intensity.points.last?.time ?? 0, preview.duration))
            let sharpness = try #require(curves.first { $0.parameter == .sharpness })
            #expect(sharpness.points.count == intensity.points.count)
            #expect(sharpness.points.allSatisfy { (0...1).contains($0.value) })
        }
        #expect(reference(of: preview.left).max() ?? 0 > 0.1)
    }

    private func reference(of samples: [Float]) -> [Float] { referenceRMS(samples) }

    @Test func aRenderedDriveReportsItsFrequencyAsSharpness() throws {
        let scratch = try scratchFolder("render")
        defer { try? FileManager.default.removeItem(at: scratch) }
        let url = scratch.appendingPathComponent("tone.s8")
        try Data(sineDrive(seconds: 0.5, leftHz: 100, rightHz: 300, amplitude: 0.5).map { UInt8(bitPattern: $0) }).write(to: url)
        let plan = try HapticPlanner.plan(for: try ClipLoader.load(url), mode: .rendered)
        let left = try #require(plan.left.curves.first { $0.parameter == .sharpness })
        let right = try #require(plan.right.curves.first { $0.parameter == .sharpness })
        #expect(abs(left.points[10].value - HapticPlanner.sharpness(forFrequency: 100)) < 0.1)
        #expect(abs(right.points[10].value - HapticPlanner.sharpness(forFrequency: 300)) < 0.1)
        let intensity = try #require(plan.left.curves.first { $0.parameter == .intensity })
        // A sine of amplitude 0.5 has an RMS of 0.354.
        #expect(abs(intensity.points[10].value - 0.3536) < 0.01)
        #expect(closeTo(plan.duration, 0.5))
        // A silent side has no event at all.
        let quiet = scratch.appendingPathComponent("quiet.s8")
        try Data(sineDrive(seconds: 0.1, leftHz: 100, rightHz: 100, amplitude: 0).map { UInt8(bitPattern: $0) }).write(to: quiet)
        #expect(try HapticPlanner.plan(for: try ClipLoader.load(quiet), mode: .rendered).isEmpty)
    }

    @Test func aSampledClipPlaysInRenderedModeOnly() async throws {
        let scratch = try scratchFolder("baked")
        defer { try? FileManager.default.removeItem(at: scratch) }
        let drive = sineDrive(seconds: 0.4, leftHz: 100, rightHz: 100, amplitude: 0.8)
        try actuatorWAV(drive).write(to: scratch.appendingPathComponent("press.wav"))
        let url = scratch.appendingPathComponent("press.tactilepattern")
        try HapticPattern(name: "Press", tracks: [
            HapticPatternTrack(id: "t", name: "Clip", events: [HapticPatternEvent(id: "a", time: 0, .audio(HapticAudioClip(path: "press.wav")))]),
        ]).write(to: url)
        let clip = try ClipLoader.load(url)
        let output = RecordingControllerOutput()
        let player = PreviewPlayer(output: output, sleep: instantSleep)
        #expect(throws: ClipLoadError.self) { try player.play(clip, mode: .native) }
        #expect(output.calls.isEmpty)
        let report = try player.play(clip, mode: .rendered)
        await player.timelineTask?.value
        #expect(abs(report.duration - 0.4) < 0.01)
        let curve = output.calls.compactMap { entry -> HapticPlanCurve? in
            if case let .hapticCurve(.leftHandle, curve) = entry.call, curve.parameter == .intensity { return curve }
            return nil
        }.first
        // 0.8 in the high byte of 16 bits is 0.8 x 127/128; over whole cycles its RMS is 0.561.
        #expect(abs((curve?.points[20].value ?? 0) - 0.561) < 0.01)
    }

    @Test func nativeModeSaysWhatItCannotPlay() throws {
        let pattern = HapticPattern(name: "Mixed", tracks: [
            HapticPatternTrack(id: "t", name: "T", events: [
                HapticPatternEvent(id: "a", time: 0, .audio(HapticAudioClip(path: "x.wav"))),
                HapticPatternEvent(id: "b", time: 0, .effect(.tone(intensity: 0.5, frequency: 100, duration: 0.2), side: .left)),
                HapticPatternEvent(id: "c", time: 0, .effect(.tone(intensity: 0.5, frequency: 100, duration: .nan), side: .left)),
                HapticPatternEvent(id: "d", time: .nan, .effect(.impact(intensity: 1), side: .both)),
                HapticPatternEvent(id: "e", time: 0, .effect(.texture(intensity: 1, grainRate: 1000, duration: 60), side: .right)),
            ]),
            HapticPatternTrack(id: "m", name: "Muted", isMuted: true, events: [
                HapticPatternEvent(id: "f", time: 0, .effect(.impact(intensity: 1), side: .both)),
            ]),
        ])
        let plan = HapticPlanner.native(pattern)
        #expect(plan.left.events == [HapticPlanEvent(kind: .continuous, time: 0, duration: 0.2, intensity: 0.5,
                                                    sharpness: HapticPlanner.sharpness(forFrequency: 100))])
        #expect(plan.combined.events.count == HapticPlanner.maximumEvents)
        #expect(plan.notes.count == 2)
        #expect(plan.notes.contains { $0.contains("rendered mode") } && plan.notes.contains { $0.contains("4096") })
    }

    @Test func aHeldRumbleLastsUntilTheNextRumbleEvent() {
        let pattern = HapticPattern(name: "Rumble", tracks: [HapticPatternTrack(id: "t", name: "T", events: [
            HapticPatternEvent(id: "a", time: 0, .rumble(Rumble(left: 255, right: 0), duration: 0)),
            HapticPatternEvent(id: "b", time: 0.5, .rumble(Rumble(left: 0, right: 0), duration: 0)),
        ])])
        let plan = HapticPlanner.native(pattern)
        #expect(plan.left.events == [HapticPlanEvent(kind: .continuous, time: 0, duration: 0.5, intensity: 1,
                                                    sharpness: HapticPlanner.sharpness(forFrequency: 55))])
        #expect(plan.right.events.isEmpty && closeTo(plan.duration, 0.5))
    }

    @Test func stopAllEndsTheClipAndReleasesTheTriggers() async throws {
        let output = RecordingControllerOutput()
        let gate = AsyncStream<Void>.makeStream()
        let player = PreviewPlayer(output: output, sleep: { _ in for await _ in gate.stream { break } })
        player.triggerGain = 1
        try player.play(try example(), mode: .native, loop: true)
        #expect(player.isPlaying)
        let task = player.timelineTask
        player.stopAll()
        gate.continuation.finish()
        await task?.value
        #expect(!player.isPlaying)
        #expect(output.calls.last?.call == .stopAll)
        #expect(output.triggerReadback(.right)?.mode == .off)
    }

    @Test func aTestBuzzIsOneSecondOnOneSide() throws {
        let output = RecordingControllerOutput()
        let player = PreviewPlayer(output: output)
        try player.testBuzz(.left)
        #expect(output.hapticEvents(.leftHandle) == [HapticPlanEvent(kind: .continuous, time: 0, duration: 1, intensity: 1, sharpness: 0.5)])
        #expect(output.hapticEvents(.rightHandle).isEmpty)
    }
}
