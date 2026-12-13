// The real controller: a DualSense through Apple's GameController driver and
// Core Haptics. Nothing here is covered by automated tests (there is no
// controller in the simulator); see iOS/docs/DEVICE_CHECKS.md.
//
// GameController cannot drive the player or mute LEDs, the speaker, the
// microphone or audio-driven haptics, so this output has none of them.

import Foundation
public import TactileCore
@preconcurrency import CoreHaptics
@preconcurrency import GameController

@MainActor
public final class LiveControllerOutput: ControllerOutput {
    public var onStatusChange: (@MainActor () -> Void)?
    public private(set) var status: ControllerStatus = .disconnected

    private var controller: GCController?
    private var engines: [HapticLocality: CHHapticEngine] = [:]
    private var players: [any CHHapticPatternPlayer] = []
    private var observers: [any NSObjectProtocol] = []
    /// Control points per parameter curve. Kept small; longer curves are split into several.
    private static let pointsPerCurve = 16

    public init() {
        let center = NotificationCenter.default
        for name in [Notification.Name.GCControllerDidConnect, .GCControllerDidDisconnect] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            })
        }
        refresh()
    }

    isolated deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    private var dualSense: GCDualSenseGamepad? { controller?.extendedGamepad as? GCDualSenseGamepad }

    /// Picks the connected DualSense and rebuilds the status. A controller
    /// that has just connected is left with both triggers off and no engine,
    /// so nothing resumes after a reconnect.
    public func refresh() {
        let found = GCController.controllers().first { $0.extendedGamepad is GCDualSenseGamepad }
        if found !== controller {
            dropEngines()
            controller = found
            dualSense?.leftTrigger.setModeOff()
            dualSense?.rightTrigger.setModeOff()
        }
        status = makeStatus()
        onStatusChange?()
    }

    private func makeStatus() -> ControllerStatus {
        guard let controller, dualSense != nil else { return .disconnected }
        let localities = controller.haptics?.supportedLocalities ?? []
        let battery = controller.battery
        let batteryState: String? = battery.map { battery in
            switch battery.batteryState {
            case .charging: "charging"
            case .discharging: "discharging"
            case .full: "full"
            case .unknown: "unknown"
            @unknown default: "unknown"
            }
        }
        return ControllerStatus(
            isConnected: true, name: controller.vendorName ?? controller.productCategory,
            batteryLevel: battery?.batteryLevel, batteryState: batteryState,
            localities: localities.map(\.rawValue).sorted(),
            hasSplitHandles: localities.contains(.leftHandle) && localities.contains(.rightHandle),
            hasAdaptiveTriggers: true, hasLight: controller.light != nil)
    }

    // MARK: Haptics

    private func engine(for locality: HapticLocality) throws -> CHHapticEngine {
        if let engine = engines[locality] { return engine }
        guard let haptics = controller?.haptics else { throw ControllerOutputError.noHaptics }
        let gcLocality: GCHapticsLocality
        switch locality {
        case .leftHandle: gcLocality = .leftHandle
        case .rightHandle: gcLocality = .rightHandle
        case .default: gcLocality = .default
        }
        guard let engine = haptics.createEngine(withLocality: gcLocality) else { throw ControllerOutputError.noHaptics }
        engine.playsHapticsOnly = true
        engine.resetHandler = { [weak self] in
            Task { @MainActor in self?.dropEngines() }
        }
        engine.stoppedHandler = { [weak self] _ in
            Task { @MainActor in self?.dropEngines() }
        }
        engines[locality] = engine
        return engine
    }

    private func dropEngines() {
        players.removeAll()
        for engine in engines.values { engine.stop(completionHandler: nil) }
        engines.removeAll()
    }

    private static func pattern(_ side: HapticSidePlan) throws -> CHHapticPattern {
        let events = side.events.map { event in
            CHHapticEvent(eventType: event.kind == .transient ? .hapticTransient : .hapticContinuous,
                          parameters: [
                              CHHapticEventParameter(parameterID: .hapticIntensity, value: event.intensity),
                              CHHapticEventParameter(parameterID: .hapticSharpness, value: event.sharpness),
                          ],
                          relativeTime: event.time, duration: event.duration)
        }
        var curves: [CHHapticParameterCurve] = []
        for curve in side.curves {
            let id: CHHapticDynamicParameter.ID = curve.parameter == .intensity ? .hapticIntensityControl : .hapticSharpnessControl
            // Long curves are cut into pieces that share their end points, so
            // the value stays continuous from one piece to the next.
            var start = 0
            while start < curve.points.count {
                let stop = min(curve.points.count, start + pointsPerCurve)
                let origin = curve.points[start].time
                let points = curve.points[start..<stop].map {
                    CHHapticParameterCurve.ControlPoint(relativeTime: $0.time - origin, value: $0.value)
                }
                curves.append(CHHapticParameterCurve(parameterID: id, controlPoints: points, relativeTime: origin))
                if stop == curve.points.count { break }
                start = stop - 1
            }
        }
        return try CHHapticPattern(events: events, parameterCurves: curves)
    }

    public func playHaptics(_ plan: HapticPlan, preferAdvancedPlayer: Bool) throws -> HapticPlayback {
        guard controller != nil else { throw ControllerOutputError.notConnected }
        stopPlayers()
        let split = status.hasSplitHandles
        let sides: [(HapticLocality, HapticSidePlan)] = split
            ? [(.leftHandle, plan.left), (.rightHandle, plan.right)]
            : [(.default, plan.combined)]
        var kind: HapticPlayerKind = preferAdvancedPlayer ? .advanced : .basic
        do {
            var prepared: [any CHHapticPatternPlayer] = []
            for (locality, side) in sides where !side.isEmpty {
                let engine = try engine(for: locality)
                try engine.start()
                let pattern = try Self.pattern(side)
                if kind == .advanced {
                    do {
                        prepared.append(try engine.makeAdvancedPlayer(with: pattern))
                        continue
                    } catch {
                        // Reported to fail on some PlayStation controllers; the basic player is the fallback.
                        kind = .basic
                    }
                }
                prepared.append(try engine.makePlayer(with: pattern))
            }
            for player in prepared { try player.start(atTime: CHHapticTimeImmediate) }
            players = prepared
        } catch let error as ControllerOutputError {
            throw error
        } catch {
            dropEngines()
            throw ControllerOutputError.engine(error.localizedDescription)
        }
        return HapticPlayback(player: kind, splitHandles: split)
    }

    private func stopPlayers() {
        for player in players { try? player.stop(atTime: CHHapticTimeImmediate) }
        players.removeAll()
    }

    public func stopHaptics() {
        stopPlayers()
        for engine in engines.values { engine.stop(completionHandler: nil) }
    }

    // MARK: Triggers and light

    private func trigger(_ side: TriggerSide) -> GCDualSenseAdaptiveTrigger? {
        side == .left ? dualSense?.leftTrigger : dualSense?.rightTrigger
    }

    public func setTrigger(_ side: TriggerSide, _ command: TriggerCommand) {
        guard let trigger = trigger(side) else { return }
        switch command {
        case .off:
            trigger.setModeOff()
        case let .feedback(start, strength):
            trigger.setModeFeedbackWithStartPosition(start, resistiveStrength: strength)
        case let .feedbackZones(strengths):
            var values = GCDualSenseAdaptiveTrigger.PositionalResistiveStrengths()
            withUnsafeMutableBytes(of: &values.values) { raw in
                let floats = raw.bindMemory(to: Float.self)
                for i in 0..<min(floats.count, strengths.count) { floats[i] = strengths[i] }
            }
            trigger.setModeFeedback(resistiveStrengths: values)
        case let .slopeFeedback(start, end, startStrength, endStrength):
            trigger.setModeSlopeFeedback(startPosition: start, endPosition: end, startStrength: startStrength, endStrength: endStrength)
        case let .weapon(start, end, strength):
            trigger.setModeWeaponWithStartPosition(start, endPosition: end, resistiveStrength: strength)
        case let .vibration(start, amplitude, frequency):
            trigger.setModeVibrationWithStartPosition(start, amplitude: amplitude, frequency: frequency)
        case let .vibrationZones(amplitudes, frequency):
            var values = GCDualSenseAdaptiveTrigger.PositionalAmplitudes()
            withUnsafeMutableBytes(of: &values.values) { raw in
                let floats = raw.bindMemory(to: Float.self)
                for i in 0..<min(floats.count, amplitudes.count) { floats[i] = amplitudes[i] }
            }
            trigger.setModeVibration(amplitudes: values, frequency: frequency)
        }
    }

    public func triggerReadback(_ side: TriggerSide) -> TriggerReadback? {
        guard let trigger = trigger(side) else { return nil }
        return TriggerReadback(mode: Self.modeName(trigger.mode), status: Self.statusName(trigger.status),
                               armPosition: trigger.armPosition, value: trigger.value)
    }

    public func setLight(_ color: LightbarColor) {
        controller?.light?.color = GCColor(red: Float(color.red) / 255, green: Float(color.green) / 255, blue: Float(color.blue) / 255)
    }

    public func stopAll() {
        stopHaptics()
        dualSense?.leftTrigger.setModeOff()
        dualSense?.rightTrigger.setModeOff()
    }

    static func modeName(_ mode: GCDualSenseAdaptiveTrigger.Mode) -> TriggerModeName {
        switch mode {
        case .off: .off
        case .feedback: .feedback
        case .weapon: .weapon
        case .vibration: .vibration
        case .slopeFeedback: .slopeFeedback
        @unknown default: .unknown
        }
    }

    static func statusName(_ status: GCDualSenseAdaptiveTrigger.Status) -> String {
        switch status {
        case .unknown: "unknown"
        case .feedbackNoLoad: "feedbackNoLoad"
        case .feedbackLoadApplied: "feedbackLoadApplied"
        case .weaponReady: "weaponReady"
        case .weaponFiring: "weaponFiring"
        case .weaponFired: "weaponFired"
        case .vibrationNotVibrating: "vibrationNotVibrating"
        case .vibrationIsVibrating: "vibrationIsVibrating"
        case .slopeFeedbackReady: "slopeFeedbackReady"
        case .slopeFeedbackApplyingLoad: "slopeFeedbackApplyingLoad"
        case .slopeFeedbackFinished: "slopeFeedbackFinished"
        @unknown default: "unknown"
        }
    }

    // MARK: Trigger input for sweeps

    /// Calls `handler` with a read-back each time the trigger's value changes
    /// (the controller's input rate). Pass nil to stop.
    public func observeTrigger(_ side: TriggerSide, handler: (@MainActor (TriggerReadback) -> Void)?) {
        guard let trigger = trigger(side) else { return }
        guard let handler else {
            trigger.valueChangedHandler = nil
            return
        }
        trigger.valueChangedHandler = { [weak self] _, _, _ in
            Task { @MainActor in
                if let readback = self?.triggerReadback(side) { handler(readback) }
            }
        }
    }
}
