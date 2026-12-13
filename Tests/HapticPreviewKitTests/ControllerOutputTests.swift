// P0-1: the recording output logs every call with a timestamp.

import Foundation
import Testing
import TactileCore
@testable import HapticPreviewKit

@MainActor
@Suite struct ControllerOutputTests {
    private func plan() -> HapticPlan {
        let tick = HapticPlanEvent(kind: .transient, time: 0.1, intensity: 0.5, sharpness: 0.25)
        let hum = HapticPlanEvent(kind: .continuous, time: 0.2, duration: 0.3, intensity: 0.4, sharpness: 0.1)
        return HapticPlan(mode: .native, left: .init(events: [tick]), right: .init(events: [hum]),
                          combined: .init(events: [tick, hum]), duration: 0.5)
    }

    @Test func logsEveryCallWithARisingTimestamp() throws {
        var now = 0.0
        let output = RecordingControllerOutput(clock: { now += 0.5; return now })
        _ = try output.playHaptics(plan(), preferAdvancedPlayer: false)
        output.setTrigger(.right, .weapon(startPosition: 0.2, endPosition: 0.6, resistiveStrength: 0.25))
        output.setLight(LightbarColor(red: 1, green: 2, blue: 3))
        output.stopHaptics()
        output.stopAll()
        #expect(output.calls.map(\.call) == [
            .playHaptics(mode: .native, player: .basic, splitHandles: true),
            .hapticEvent(.leftHandle, plan().left.events[0]),
            .hapticEvent(.rightHandle, plan().right.events[0]),
            .trigger(.right, .weapon(startPosition: 0.2, endPosition: 0.6, resistiveStrength: 0.25)),
            .light(LightbarColor(red: 1, green: 2, blue: 3)),
            .stopHaptics,
            .stopAll,
        ])
        #expect(output.calls.map(\.timestamp) == [0.5, 1.0, 1.5, 2.0, 2.5, 3.0, 3.5])
    }

    @Test func usesTheDefaultLocalityWithoutSeparateHandles() throws {
        var status = RecordingControllerOutput.simulatedDualSense
        status.hasSplitHandles = false
        status.localities = ["Default"]
        let output = RecordingControllerOutput(status: status)
        let playback = try output.playHaptics(plan(), preferAdvancedPlayer: false)
        #expect(!playback.splitHandles)
        #expect(output.hapticEvents(.default).count == 2)
        #expect(output.hapticEvents(.leftHandle).isEmpty && output.hapticEvents(.rightHandle).isEmpty)
    }

    @Test func fallsBackToTheBasicPlayerAndRecordsIt() throws {
        let output = RecordingControllerOutput()
        #expect(try output.playHaptics(plan(), preferAdvancedPlayer: true).player == .advanced)
        output.advancedPlayerFails = true
        #expect(try output.playHaptics(plan(), preferAdvancedPlayer: true).player == .basic)
    }

    @Test func refusesToPlayWhenDisconnected() {
        let output = RecordingControllerOutput(status: .disconnected)
        #expect(throws: ControllerOutputError.notConnected) { try output.playHaptics(plan(), preferAdvancedPlayer: false) }
        #expect(output.triggerReadback(.left) == nil)
    }

    @Test func readBackFollowsAcceptedCommandsOnly() {
        let output = RecordingControllerOutput()
        output.setTrigger(.left, .feedback(startPosition: 0, resistiveStrength: 1))
        #expect(output.triggerReadback(.left)?.mode == .feedback)
        output.triggersAcceptCommands = false
        output.setTrigger(.left, .off)
        #expect(output.triggerReadback(.left)?.mode == .feedback)
    }

    @Test func reportsStatusChanges() {
        let output = RecordingControllerOutput()
        var changes = 0
        output.onStatusChange = { changes += 1 }
        output.status = .disconnected
        #expect(changes == 1 && !output.status.isConnected)
    }
}
