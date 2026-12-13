// Everything Haptic Preview sends to a controller goes through
// `ControllerOutput`. `LiveControllerOutput` drives a DualSense through
// GameController and Core Haptics; `RecordingControllerOutput` logs every call
// with a timestamp, so tests and the simulator run the same code paths with no
// controller.

public import Foundation
public import TactileCore

/// How a clip is turned into Core Haptics events.
public enum PlaybackMode: String, Sendable, Hashable, Codable, CaseIterable {
    /// Each pattern event becomes a transient or continuous event.
    case native
    /// The pattern is rendered to Tactile's 3 kHz signal, then followed with
    /// intensity and sharpness curves.
    case rendered
}

/// Which Core Haptics player played a plan.
public enum HapticPlayerKind: String, Sendable, Hashable, Codable {
    case basic, advanced
}

/// Where a plan's events play.
public enum HapticLocality: String, Sendable, Hashable, Codable {
    case leftHandle, rightHandle
    /// The controller's default locality, used when it has no separate handles.
    case `default`
}

/// One Core Haptics event, in the values the framework takes.
public struct HapticPlanEvent: Sendable, Hashable {
    public enum Kind: String, Sendable, Hashable {
        case transient, continuous
    }

    public var kind: Kind
    /// Seconds from the start of the clip.
    public var time: Double
    /// Seconds; 0 for a transient.
    public var duration: Double
    /// 0…1.
    public var intensity: Float
    /// 0…1.
    public var sharpness: Float

    public init(kind: Kind, time: Double, duration: Double = 0, intensity: Float, sharpness: Float) {
        self.kind = kind
        self.time = time
        self.duration = duration
        self.intensity = intensity
        self.sharpness = sharpness
    }
}

/// A parameter curve over a whole side: linear between points.
public struct HapticPlanCurve: Sendable, Hashable {
    public enum Parameter: String, Sendable, Hashable {
        /// Multiplies event intensity (0…1).
        case intensity
        /// Added to event sharpness (events in a rendered plan have sharpness 0).
        case sharpness
    }

    public struct Point: Sendable, Hashable {
        public var time: Double
        public var value: Float

        public init(time: Double, value: Float) {
            self.time = time
            self.value = value
        }
    }

    public var parameter: Parameter
    public var points: [Point]

    public init(parameter: Parameter, points: [Point]) {
        self.parameter = parameter
        self.points = points
    }
}

/// The events and curves for one locality.
public struct HapticSidePlan: Sendable, Hashable {
    public var events: [HapticPlanEvent]
    public var curves: [HapticPlanCurve]

    public init(events: [HapticPlanEvent] = [], curves: [HapticPlanCurve] = []) {
        self.events = events
        self.curves = curves
    }

    public var isEmpty: Bool { events.isEmpty }
}

/// A whole clip as Core Haptics events. `left` and `right` are used when the
/// controller lists separate handle localities, `combined` otherwise.
public struct HapticPlan: Sendable, Hashable {
    public var mode: PlaybackMode
    public var left: HapticSidePlan
    public var right: HapticSidePlan
    public var combined: HapticSidePlan
    /// Seconds until the last event ends.
    public var duration: Double
    /// What the plan could not carry (shown on screen).
    public var notes: [String]

    public init(mode: PlaybackMode, left: HapticSidePlan, right: HapticSidePlan, combined: HapticSidePlan,
                duration: Double, notes: [String] = []) {
        self.mode = mode
        self.left = left
        self.right = right
        self.combined = combined
        self.duration = duration
        self.notes = notes
    }

    public var isEmpty: Bool { left.isEmpty && right.isEmpty && combined.isEmpty }
}

/// What actually played.
public struct HapticPlayback: Sendable, Hashable {
    public var player: HapticPlayerKind
    /// True when the left and right handle localities were used.
    public var splitHandles: Bool

    public init(player: HapticPlayerKind, splitHandles: Bool) {
        self.player = player
        self.splitHandles = splitHandles
    }
}

/// A GameController adaptive-trigger call with its arguments (all 0…1).
public enum TriggerCommand: Sendable, Hashable {
    case off
    case feedback(startPosition: Float, resistiveStrength: Float)
    /// Ten per-zone strengths.
    case feedbackZones(resistiveStrengths: [Float])
    case slopeFeedback(startPosition: Float, endPosition: Float, startStrength: Float, endStrength: Float)
    case weapon(startPosition: Float, endPosition: Float, resistiveStrength: Float)
    case vibration(startPosition: Float, amplitude: Float, frequency: Float)
    /// Ten per-zone amplitudes.
    case vibrationZones(amplitudes: [Float], frequency: Float)

    /// The mode the trigger should report once it has accepted the command.
    public var expectedMode: TriggerModeName {
        switch self {
        case .off: .off
        case .feedback, .feedbackZones: .feedback
        case .slopeFeedback: .slopeFeedback
        case .weapon: .weapon
        case .vibration, .vibrationZones: .vibration
        }
    }
}

/// `GCDualSenseAdaptiveTrigger.Mode` by name.
public enum TriggerModeName: String, Sendable, Hashable, Codable, CaseIterable {
    case off, feedback, weapon, vibration, slopeFeedback
    /// A mode value this build does not know.
    case unknown
}

/// What a trigger reports about itself.
public struct TriggerReadback: Sendable, Hashable {
    public var mode: TriggerModeName
    /// `GCDualSenseAdaptiveTrigger.Status` by name.
    public var status: String
    /// 0…1.
    public var armPosition: Float
    /// The analog pull, 0…1.
    public var value: Float

    public init(mode: TriggerModeName, status: String, armPosition: Float, value: Float) {
        self.mode = mode
        self.status = status
        self.armPosition = armPosition
        self.value = value
    }
}

/// What the Controller screen shows.
public struct ControllerStatus: Sendable, Hashable {
    public var isConnected: Bool
    /// Product name as GameController reports it; empty when disconnected.
    public var name: String
    /// 0…1, nil when the controller does not report it.
    public var batteryLevel: Float?
    public var batteryState: String?
    /// Raw names of the supported haptic localities, sorted.
    public var localities: [String]
    /// True when the left and right handles can be driven separately.
    public var hasSplitHandles: Bool
    public var hasAdaptiveTriggers: Bool
    public var hasLight: Bool

    public init(isConnected: Bool, name: String = "", batteryLevel: Float? = nil, batteryState: String? = nil,
                localities: [String] = [], hasSplitHandles: Bool = false, hasAdaptiveTriggers: Bool = false,
                hasLight: Bool = false) {
        self.isConnected = isConnected
        self.name = name
        self.batteryLevel = batteryLevel
        self.batteryState = batteryState
        self.localities = localities
        self.hasSplitHandles = hasSplitHandles
        self.hasAdaptiveTriggers = hasAdaptiveTriggers
        self.hasLight = hasLight
    }

    public static let disconnected = ControllerStatus(isConnected: false)
}

/// Why a play request did nothing.
public enum ControllerOutputError: Error, Sendable, Equatable, CustomStringConvertible {
    case notConnected
    case noHaptics
    case engine(String)

    public var description: String {
        switch self {
        case .notConnected: "No DualSense is connected."
        case .noHaptics: "This controller has no haptics engine."
        case let .engine(reason): "The haptics engine failed: \(reason)"
        }
    }
}

/// The controller as Haptic Preview uses it.
@MainActor
public protocol ControllerOutput: AnyObject {
    var status: ControllerStatus { get }
    /// Called when a controller connects, disconnects or changes.
    var onStatusChange: (@MainActor () -> Void)? { get set }
    /// Starts `plan` at once, replacing anything playing. All of a clip's
    /// events are scheduled in one pattern per locality.
    func playHaptics(_ plan: HapticPlan, preferAdvancedPlayer: Bool) throws -> HapticPlayback
    func stopHaptics()
    func setTrigger(_ side: TriggerSide, _ command: TriggerCommand)
    /// Nil when there is no adaptive trigger to read.
    func triggerReadback(_ side: TriggerSide) -> TriggerReadback?
    func setLight(_ color: LightbarColor)
    /// Both triggers off and the haptics engines stopped.
    func stopAll()
}

/// One logged call.
public struct RecordedCall: Sendable, Hashable {
    public enum Call: Sendable, Hashable {
        case playHaptics(mode: PlaybackMode, player: HapticPlayerKind, splitHandles: Bool)
        case hapticEvent(HapticLocality, HapticPlanEvent)
        case hapticCurve(HapticLocality, HapticPlanCurve)
        case stopHaptics
        case trigger(TriggerSide, TriggerCommand)
        case light(LightbarColor)
        case stopAll
    }

    /// Seconds on the output's clock when the call arrived.
    public var timestamp: Double
    public var call: Call
}

/// A controller that only writes down what it was asked to do.
@MainActor
public final class RecordingControllerOutput: ControllerOutput {
    public private(set) var calls: [RecordedCall] = []
    public var onStatusChange: (@MainActor () -> Void)?
    public var status: ControllerStatus {
        didSet { onStatusChange?() }
    }

    /// When true, asking for the advanced player throws and the basic one plays.
    public var advancedPlayerFails = false
    /// When false, a set call leaves the read-back mode unchanged, as a
    /// trigger that ignored the call would.
    public var triggersAcceptCommands = true
    /// Arm positions reported by read-back, for tests and replay.
    public var armPosition: [TriggerSide: Float] = [:]

    private var modes: [TriggerSide: TriggerModeName] = [.left: .off, .right: .off]
    private let clock: @MainActor () -> Double

    public init(status: ControllerStatus = RecordingControllerOutput.simulatedDualSense,
                clock: @escaping @MainActor () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.status = status
        self.clock = clock
    }

    /// The status of the stand-in controller used by tests and replay.
    public static let simulatedDualSense = ControllerStatus(
        isConnected: true, name: "Simulated DualSense", batteryLevel: 1, batteryState: "full",
        localities: ["Default", "LeftHandle", "RightHandle"], hasSplitHandles: true, hasAdaptiveTriggers: true,
        hasLight: true)

    private func log(_ call: RecordedCall.Call) {
        calls.append(RecordedCall(timestamp: clock(), call: call))
    }

    public func clear() { calls.removeAll() }

    public func playHaptics(_ plan: HapticPlan, preferAdvancedPlayer: Bool) throws -> HapticPlayback {
        guard status.isConnected else { throw ControllerOutputError.notConnected }
        let player: HapticPlayerKind = preferAdvancedPlayer && !advancedPlayerFails ? .advanced : .basic
        let playback = HapticPlayback(player: player, splitHandles: status.hasSplitHandles)
        log(.playHaptics(mode: plan.mode, player: player, splitHandles: playback.splitHandles))
        let sides: [(HapticLocality, HapticSidePlan)] = playback.splitHandles
            ? [(.leftHandle, plan.left), (.rightHandle, plan.right)]
            : [(.default, plan.combined)]
        for (locality, side) in sides {
            for event in side.events { log(.hapticEvent(locality, event)) }
            for curve in side.curves { log(.hapticCurve(locality, curve)) }
        }
        return playback
    }

    public func stopHaptics() { log(.stopHaptics) }

    public func setTrigger(_ side: TriggerSide, _ command: TriggerCommand) {
        log(.trigger(side, command))
        if triggersAcceptCommands { modes[side] = command.expectedMode }
    }

    public func triggerReadback(_ side: TriggerSide) -> TriggerReadback? {
        guard status.isConnected, status.hasAdaptiveTriggers else { return nil }
        let mode = modes[side] ?? .off
        let position = armPosition[side] ?? 0
        return TriggerReadback(mode: mode, status: mode == .off ? "unknown" : "\(mode.rawValue)Ready",
                               armPosition: position, value: position)
    }

    public func setLight(_ color: LightbarColor) { log(.light(color)) }

    public func stopAll() {
        log(.stopAll)
        if triggersAcceptCommands { modes = [.left: .off, .right: .off] }
    }

    /// The haptic events logged for `locality`, in the order they were scheduled.
    public func hapticEvents(_ locality: HapticLocality) -> [HapticPlanEvent] {
        calls.compactMap { entry in
            if case let .hapticEvent(l, event) = entry.call, l == locality { return event }
            return nil
        }
    }

    /// The trigger commands logged for `side`.
    public func triggerCommands(_ side: TriggerSide) -> [TriggerCommand] {
        calls.compactMap { entry in
            if case let .trigger(s, command) = entry.call, s == side { return command }
            return nil
        }
    }
}
