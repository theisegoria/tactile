// Plays a loaded clip on a `ControllerOutput`: the haptic plan in one go, and
// the clip's trigger and light changes on a clock beside it, as Tactile's own
// pattern player does on the Mac.

import Foundation
import TactileCore
public import TactileHaptics

/// What one play request did.
public struct PlaybackReport: Sendable, Hashable {
    public var clipName: String
    public var mode: PlaybackMode
    public var playback: HapticPlayback?
    /// Seconds the haptic plan lasts.
    public var duration: Double
    /// Lines for the screen: what was skipped or could not be mapped.
    public var notes: [String]
}

@MainActor
public final class PreviewPlayer {
    public let output: any ControllerOutput
    /// Scales trigger strengths and amplitudes (0.1…1). Starts at Composer's 25%.
    public var triggerGain: Float = TriggerMapper.defaultGain
    /// Scales haptic intensity (0…1).
    public var hapticGain: Float = 1
    /// Try the advanced Core Haptics player first; the basic one is the default.
    public var preferAdvancedPlayer = false
    public private(set) var isPlaying = false
    public private(set) var lastReport: PlaybackReport?

    private let sleep: @Sendable (Double) async -> Void
    private var generation = 0
    /// The task applying the current clip's trigger and light changes and
    /// loops. Tests await it.
    public private(set) var timelineTask: Task<Void, Never>?

    public init(output: any ControllerOutput, sleep: @escaping @Sendable (Double) async -> Void = TriggerApplier.taskSleep) {
        self.output = output
        self.sleep = sleep
    }

    /// Plays `clip` from its start, replacing whatever is playing.
    @discardableResult
    public func play(_ clip: LoadedClip, mode: PlaybackMode, loop: Bool = false) throws -> PlaybackReport {
        let plan = try HapticPlanner.plan(for: clip, mode: mode, gain: hapticGain)
        var controls: [HapticPatternControl] = []
        var notes = plan.notes
        if case let .pattern(pattern, _) = clip.content {
            controls = pattern.controlTimeline()
            notes += unavailableTriggerNotes(in: pattern)
        }
        cancelTimeline()
        generation += 1
        let token = generation
        let playback = plan.isEmpty ? nil : try output.playHaptics(plan, preferAdvancedPlayer: preferAdvancedPlayer)
        if plan.isEmpty, controls.isEmpty { notes.append("Nothing in this clip can play on this controller.") }
        isPlaying = true
        let report = PlaybackReport(clipName: clip.name, mode: mode, playback: playback, duration: plan.duration, notes: notes)
        lastReport = report
        let length = max(plan.duration, controls.last?.time ?? 0)
        timelineTask = Task { [weak self] in
            await self?.run(controls: controls, plan: plan, length: length, loop: loop, token: token)
        }
        return report
    }

    private func run(controls: [HapticPatternControl], plan: HapticPlan, length: Double, loop: Bool, token: Int) async {
        repeat {
            var now = 0.0
            for control in controls {
                await sleep(control.time - now)
                guard token == generation, !Task.isCancelled else { return }
                now = control.time
                apply(control.change)
            }
            await sleep(length - now)
            guard token == generation, !Task.isCancelled else { return }
            if loop, length > 0, !plan.isEmpty {
                do {
                    _ = try output.playHaptics(plan, preferAdvancedPlayer: preferAdvancedPlayer)
                } catch {
                    break
                }
            }
        } while loop && length > 0
        if token == generation { isPlaying = false }
    }

    private func apply(_ change: HapticPatternControl.Change) {
        switch change {
        case let .trigger(side, effect):
            if let command = TriggerMapper.map(TriggerEffectSpec(decoding: effect), gain: triggerGain).command {
                output.setTrigger(side, command)
            }
        case let .lightbar(color):
            output.setLight(color)
        }
    }

    private func unavailableTriggerNotes(in pattern: HapticPattern) -> [String] {
        var notes = Set<String>()
        for track in pattern.tracks where !track.isMuted {
            for event in track.events {
                guard case let .trigger(_, spec) = event.action else { continue }
                switch TriggerMapper.map(spec, gain: triggerGain) {
                case .command: break
                case let .unavailable(reason), let .invalid(reason): notes.insert(reason)
                }
            }
        }
        return notes.sorted()
    }

    private func cancelTimeline() {
        timelineTask?.cancel()
        timelineTask = nil
    }

    /// Stops haptics and the clip's clock, and switches both triggers off.
    public func stopAll() {
        generation += 1
        cancelTimeline()
        isPlaying = false
        output.stopAll()
    }

    /// A one-second buzz on one side, for the Controller screen.
    public func testBuzz(_ side: HapticSide) throws {
        let event = HapticPlanEvent(kind: .continuous, time: 0, duration: 1, intensity: min(max(hapticGain, 0), 1), sharpness: 0.5)
        let on = HapticSidePlan(events: [event])
        let plan = HapticPlan(mode: .native, left: side == .right ? HapticSidePlan() : on,
                              right: side == .left ? HapticSidePlan() : on, combined: on, duration: 1)
        cancelTimeline()
        generation += 1
        _ = try output.playHaptics(plan, preferAdvancedPlayer: preferAdvancedPlayer)
    }
}
