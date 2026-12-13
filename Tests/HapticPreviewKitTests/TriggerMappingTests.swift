// P0-4: Tactile's trigger effects mapped to GameController calls, with read-back.

import Foundation
import Testing
import TactileCore
@testable import HapticPreviewKit

@MainActor
@Suite struct TriggerMappingTests {
    @Test func everyTactilePresetMapsToItsCallOrIsUnavailable() {
        func map(_ preset: TriggerPreset, gain: Float = 1) -> TriggerMapping { TriggerMapper.map(preset.spec, gain: gain) }
        #expect(map(.off) == .command(.off))
        #expect(map(.weaponTrigger) == .command(.weapon(startPosition: 2.0 / 9, endPosition: 6.0 / 9, resistiveStrength: 1)))
        #expect(map(.brakePedal) == .command(.slopeFeedback(startPosition: 0, endPosition: 1, startStrength: 0.125, endStrength: 1)))
        #expect(map(.clickDetent) == .command(.weapon(startPosition: 4.0 / 9, endPosition: 5.0 / 9, resistiveStrength: 1)))
        for (preset, name) in [(TriggerPreset.bowDraw, "bow"), (.machineGun, "machine"), (.gallop, "galloping")] {
            #expect(map(preset) == .unavailable(reason: "\(name) is an unofficial trigger mode; GameController cannot play it."))
        }
        #expect(TriggerPreset.allCases.count == 7)
        // Composer's default gain: a quarter of the strength, positions unchanged.
        #expect(map(.weaponTrigger, gain: TriggerMapper.defaultGain)
            == .command(.weapon(startPosition: 2.0 / 9, endPosition: 6.0 / 9, resistiveStrength: 0.25)))
        #expect(TriggerMapper.defaultGain == 0.25)
    }

    @Test func theRestOfTheTableMaps() {
        #expect(TriggerMapper.map(.feedback(position: 3, strength: 4), gain: 1)
            == .command(.feedback(startPosition: 3.0 / 9, resistiveStrength: 0.5)))
        #expect(TriggerMapper.map(.feedback(position: 3, strength: 0), gain: 1) == .command(.off))
        #expect(TriggerMapper.map(.multiplePositionFeedback(strengths: [0, 0, 1, 2, 3, 4, 5, 6, 7, 8]), gain: 0.5)
            == .command(.feedbackZones(resistiveStrengths: [0, 0, 0.0625, 0.125, 0.1875, 0.25, 0.3125, 0.375, 0.4375, 0.5])))
        // GameController's vibration frequency is normalized, so Tactile's 0-255 Hz is divided by 255.
        #expect(TriggerMapper.map(.vibration(position: 9, amplitude: 8, frequency: 51), gain: 1)
            == .command(.vibration(startPosition: 1, amplitude: 1, frequency: 0.2)))
        #expect(TriggerMapper.map(.multiplePositionVibration(frequency: 255, amplitudes: [8, 0, 0, 0, 0, 0, 0, 0, 0, 4]), gain: 1)
            == .command(.vibrationZones(amplitudes: [1, 0, 0, 0, 0, 0, 0, 0, 0, 0.5], frequency: 1)))
        #expect(TriggerMapper.map(.raw(bytes: [1, 2, 3]), gain: 1)
            == .unavailable(reason: "raw is an unofficial trigger mode; GameController cannot play it."))
    }

    @Test func invalidEffectsCarryTactilesMessage() {
        let error = TriggerEffect.ValidationError.outOfRange(parameter: "start", value: 1, allowed: 2...7)
        #expect(TriggerMapper.map(.weapon(start: 1, end: 6, strength: 8), gain: 1) == .invalid(reason: "\(error)"))
        #expect(TriggerMapper.clampedGain(5) == 1 && TriggerMapper.clampedGain(0) == 0.1 && TriggerMapper.clampedGain(.nan) == 0.25)
    }

    @Test func aSetCallIsReadBack() async {
        let output = RecordingControllerOutput()
        let applier = TriggerApplier(output: output, sleep: instantSleep)
        let results = await applier.apply(TriggerPreset.weaponTrigger.spec, to: [.left, .right], gain: 0.25)
        #expect(output.triggerCommands(.left) == [.weapon(startPosition: 2.0 / 9, endPosition: 6.0 / 9, resistiveStrength: 0.25)])
        #expect(output.triggerCommands(.right) == output.triggerCommands(.left))
        guard case let .accepted(readback)? = results[.right] else {
            Issue.record("not accepted")
            return
        }
        #expect(readback.mode == .weapon)
        #expect(results[.left]?.message == "Trigger mode: weapon, status: weaponReady")
    }

    @Test func anIgnoredSetCallIsReportedNotAssumed() async {
        let output = RecordingControllerOutput()
        output.triggersAcceptCommands = false
        var polls = 0
        let counter = Counter()
        let applier = TriggerApplier(output: output, attempts: 4, sleep: { _ in await counter.increment() })
        let result = await applier.apply(.feedback(position: 0, strength: 8), to: [.right], gain: 1)[.right]
        polls = await counter.value
        #expect(polls == 3)
        #expect(result == .notAccepted(expected: .feedback, readback: TriggerReadback(mode: .off, status: "unknown", armPosition: 0, value: 0)))
        #expect(result?.message == "The trigger did not accept the effect (asked for feedback, reads off).")
        #expect(result?.wasSent == true)
    }

    @Test func unofficialEffectsSendNothing() async {
        let output = RecordingControllerOutput()
        let results = await TriggerApplier(output: output, sleep: instantSleep).apply(TriggerPreset.bowDraw.spec, to: [.left], gain: 1)
        #expect(output.calls.isEmpty)
        #expect(results[.left]?.wasSent == false)
        #expect(results[.left]?.message == "bow is an unofficial trigger mode; GameController cannot play it.")
    }

    @Test func offReleasesAndReadsBackOff() async {
        let output = RecordingControllerOutput()
        let applier = TriggerApplier(output: output, sleep: instantSleep)
        _ = await applier.apply(.feedback(position: 0, strength: 8), to: [.right], gain: 1)
        let off = await applier.apply(.off, to: [.right], gain: 1)[.right]
        #expect(off == .accepted(TriggerReadback(mode: .off, status: "unknown", armPosition: 0, value: 0)))
    }
}

private actor Counter {
    var value = 0
    func increment() { value += 1 }
}
