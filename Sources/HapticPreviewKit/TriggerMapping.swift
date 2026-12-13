// Tactile's integer trigger model mapped to GameController's normalized
// floats. GameController has ten discrete positions
// (`GCDualSenseAdaptiveTrigger.discretePositionCount`), so position p of 0–9
// is p/9; strengths and amplitudes of 0–8 are s/8 times the gain. The
// vibration frequency argument is normalized 0–1 in GameController, so
// Tactile's 0–255 Hz is divided by 255. The unofficial modes have no
// GameController call.

public import TactileCore

/// The outcome of mapping one Tactile effect.
public enum TriggerMapping: Sendable, Hashable {
    case command(TriggerCommand)
    /// GameController has no call for this effect; nothing is sent.
    case unavailable(reason: String)
    /// Tactile's own validation rejected the parameters; `reason` is its message.
    case invalid(reason: String)

    public var command: TriggerCommand? {
        if case let .command(command) = self { return command }
        return nil
    }
}

public enum TriggerMapper {
    /// Gain Composer's own Mac trial starts at.
    public static let defaultGain: Float = 0.25
    public static let gainRange: ClosedRange<Float> = 0.1...1
    /// Highest position index in Tactile's model.
    static let lastPosition: Float = 9
    static let fullStrength: Float = 8
    static let fullFrequency: Float = 255

    public static func clampedGain(_ gain: Float) -> Float {
        gain.isNaN ? defaultGain : min(max(gain, gainRange.lowerBound), gainRange.upperBound)
    }

    /// Maps `spec` with `gain` applied to strengths and amplitudes. Positions
    /// and frequency are not scaled.
    public static func map(_ spec: TriggerEffectSpec, gain: Float) -> TriggerMapping {
        do {
            _ = try spec.effect()
        } catch {
            return .invalid(reason: "\(error)")
        }
        let g = clampedGain(gain)
        func position(_ p: Int) -> Float { Float(p) / lastPosition }
        func strength(_ s: Int) -> Float { min(1, Float(s) / fullStrength * g) }
        func frequency(_ f: Int) -> Float { min(1, max(0, Float(f) / fullFrequency)) }
        switch spec {
        case .off:
            return .command(.off)
        case let .feedback(p, s):
            // Tactile encodes strength 0 as off.
            guard s > 0 else { return .command(.off) }
            return .command(.feedback(startPosition: position(p), resistiveStrength: strength(s)))
        case let .multiplePositionFeedback(strengths):
            guard strengths.contains(where: { $0 > 0 }) else { return .command(.off) }
            return .command(.feedbackZones(resistiveStrengths: strengths.map(strength)))
        case let .slopeFeedback(sp, ep, ss, es):
            return .command(.slopeFeedback(startPosition: position(sp), endPosition: position(ep),
                                           startStrength: strength(ss), endStrength: strength(es)))
        case let .weapon(start, end, s):
            guard s > 0 else { return .command(.off) }
            return .command(.weapon(startPosition: position(start), endPosition: position(end), resistiveStrength: strength(s)))
        case let .vibration(p, a, f):
            guard a > 0, f > 0 else { return .command(.off) }
            return .command(.vibration(startPosition: position(p), amplitude: strength(a), frequency: frequency(f)))
        case let .multiplePositionVibration(f, amplitudes):
            guard f > 0, amplitudes.contains(where: { $0 > 0 }) else { return .command(.off) }
            return .command(.vibrationZones(amplitudes: amplitudes.map(strength), frequency: frequency(f)))
        case .bow, .galloping, .machine, .raw:
            return .unavailable(reason: "\(spec.typeName) is an unofficial trigger mode; GameController cannot play it.")
        }
    }
}

/// The result of setting a trigger and reading it back.
public enum TriggerApplyResult: Sendable, Hashable {
    /// The trigger reports the expected mode.
    case accepted(TriggerReadback)
    /// The read-back mode did not change to the expected one.
    case notAccepted(expected: TriggerModeName, readback: TriggerReadback)
    /// The command was sent but there is no trigger to read back.
    case unreadable
    case unavailable(reason: String)
    case invalid(reason: String)

    /// The line shown under the trigger controls.
    public var message: String {
        switch self {
        case let .accepted(readback): "Trigger mode: \(readback.mode.rawValue), status: \(readback.status)"
        case let .notAccepted(expected, readback):
            "The trigger did not accept the effect (asked for \(expected.rawValue), reads \(readback.mode.rawValue))."
        case .unreadable: "Sent, but the trigger cannot be read back."
        case let .unavailable(reason): reason
        case let .invalid(reason): "Tactile rejects this effect: \(reason)"
        }
    }

    public var wasSent: Bool {
        switch self {
        case .accepted, .notAccepted, .unreadable: true
        case .unavailable, .invalid: false
        }
    }
}

/// Sets a trigger and checks that the controller took the effect. The mode
/// property needs a reply from the controller, so it is polled for a short
/// time instead of being read straight after the call.
@MainActor
public struct TriggerApplier {
    public var output: any ControllerOutput
    /// Seconds between read-backs and how many to try.
    public var pollInterval: Double
    public var attempts: Int
    public var sleep: @Sendable (Double) async -> Void

    public init(output: any ControllerOutput, pollInterval: Double = 0.05, attempts: Int = 10,
                sleep: @escaping @Sendable (Double) async -> Void = TriggerApplier.taskSleep) {
        self.output = output
        self.pollInterval = pollInterval
        self.attempts = attempts
        self.sleep = sleep
    }

    public static let taskSleep: @Sendable (Double) async -> Void = { seconds in
        try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
    }

    public func apply(_ spec: TriggerEffectSpec, to sides: [TriggerSide], gain: Float) async -> [TriggerSide: TriggerApplyResult] {
        var results: [TriggerSide: TriggerApplyResult] = [:]
        let command: TriggerCommand
        switch TriggerMapper.map(spec, gain: gain) {
        case let .command(mapped): command = mapped
        case let .unavailable(reason):
            for side in sides { results[side] = .unavailable(reason: reason) }
            return results
        case let .invalid(reason):
            for side in sides { results[side] = .invalid(reason: reason) }
            return results
        }
        for side in sides { output.setTrigger(side, command) }
        for side in sides { results[side] = await confirm(command, on: side) }
        return results
    }

    private func confirm(_ command: TriggerCommand, on side: TriggerSide) async -> TriggerApplyResult {
        var last: TriggerReadback?
        for attempt in 0..<max(1, attempts) {
            guard let readback = output.triggerReadback(side) else { return .unreadable }
            if readback.mode == command.expectedMode { return .accepted(readback) }
            last = readback
            if attempt + 1 < attempts { await sleep(pollInterval) }
        }
        guard let last else { return .unreadable }
        return .notAccepted(expected: command.expectedMode, readback: last)
    }
}
