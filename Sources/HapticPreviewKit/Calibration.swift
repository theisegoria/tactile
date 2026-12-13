// Hosting Haptic Composer's paired calibration trials. Composer prepares a
// `pair-NN` folder holding only `A.<ext>` and `B.<ext>`; the phone plays them
// as A and B, never showing which setting each carries, and writes an answer
// file that Composer checks against its session by the pair hash. Composer
// stays the only writer of the session folder.
//
// Only the adaptive-trigger comparison is reproduced faithfully. Sampled
// `.s8` pairs can only be followed through Core Haptics, so they are marked
// approximate and skipped unless the owner allows them.

public import Foundation
import TactileCore
public import CompanionFormat

public enum CalibrationError: Error, Sendable, Equatable, CustomStringConvertible {
    case notAPair(String)
    case unsupportedFiles(String)
    case noTrial
    case needsBothAlternatives
    case needsFeltBoth
    case skipTakesNoConfirmation
    case alreadyAnswered(Int)

    public var description: String {
        switch self {
        case let .notAPair(reason): "This is not a calibration pair: \(reason)"
        case let .unsupportedFiles(ext): "Calibration pairs are .tactiletrigger or .s8 files, not .\(ext)."
        case .noTrial: "Open a calibration pair first."
        case .needsBothAlternatives: "Play both A and B before choosing."
        case .needsFeltBoth: "Confirm that you felt both alternatives, or skip the trial."
        case .skipTakesNoConfirmation: "A skipped trial records no observation, so it cannot be confirmed as felt."
        case let .alreadyAnswered(trial): "Trial \(trial) already has an answer; each answer is final."
        }
    }
}

/// One trial as it arrived on the phone.
public struct CalibrationTrial: Sendable {
    public enum Alternative: String, Sendable, Hashable, CaseIterable {
        case a = "A", b = "B"
    }

    public var number: Int
    /// File extension shared by both alternatives.
    public var fileExtension: String
    public var pairSHA256: String
    public var fidelity: CalibrationAnswer.Fidelity
    public var a: LoadedClip
    public var b: LoadedClip

    public func clip(_ alternative: Alternative) -> LoadedClip { alternative == .a ? a : b }

    /// `trigger` for adaptive-trigger pairs, `rendered` for sampled drives.
    public var hostMode: String { fileExtension == TriggerDocument.fileExtension ? "trigger" : "rendered" }

    /// The trial number in a folder named `pair-NN`.
    public static func number(inFolderNamed name: String) -> Int? {
        guard name.hasPrefix("pair-"), let number = Int(name.dropFirst("pair-".count)), number > 0 else { return nil }
        return number
    }

    /// Loads a pair folder. `number` is needed when the folder is not named `pair-NN`.
    public static func load(folder: URL, number: Int? = nil) throws -> CalibrationTrial {
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { !$0.hasPrefix(".") }.sorted()
        } catch {
            throw CalibrationError.notAPair("the folder cannot be read")
        }
        guard names.count == 2 else { throw CalibrationError.notAPair("expected exactly two files, A and B") }
        let urls = names.map { folder.appendingPathComponent($0) }
        let ext = urls[0].pathExtension
        guard urls[1].pathExtension == ext, names[0] == "A." + ext, names[1] == "B." + ext else {
            throw CalibrationError.notAPair("expected A and B with the same extension")
        }
        guard ext == TriggerDocument.fileExtension || ext == ClipLoader.driveExtension else {
            throw CalibrationError.unsupportedFiles(ext)
        }
        guard let trialNumber = number ?? Self.number(inFolderNamed: folder.lastPathComponent) else {
            throw CalibrationError.notAPair("the folder is not named pair-NN, so the trial number is unknown")
        }
        var files: [String: Data] = [:]
        for (name, url) in zip(names, urls) {
            guard let data = try? Data(contentsOf: url) else { throw CalibrationError.notAPair("\(name) cannot be read") }
            files[name] = data
        }
        guard files[names[0]] != files[names[1]] else { throw CalibrationError.notAPair("A and B are the same file") }
        return CalibrationTrial(
            number: trialNumber, fileExtension: ext, pairSHA256: CalibrationAnswer.pairSHA256(files: files),
            fidelity: ext == TriggerDocument.fileExtension ? .faithful : .approximate,
            a: try ClipLoader.load(urls[0]), b: try ClipLoader.load(urls[1]))
    }
}

/// Runs trials one at a time and produces answer files.
@MainActor
public final class CalibrationHost {
    public static let approximateSkipReason =
        "The phone can only approximate sampled actuator clips through Core Haptics, so this trial was not tried."

    public let player: PreviewPlayer
    /// Allow approximate (`.s8`) trials instead of skipping them.
    public var allowsApproximateTrials = false
    /// The session folder's name, typed by the owner.
    public private(set) var session = ""
    /// The trigger gain held for the whole session; nil outside a session.
    public private(set) var lockedGain: Float?
    public private(set) var trial: CalibrationTrial?
    public private(set) var played: Set<CalibrationTrial.Alternative> = []
    public private(set) var answered: Set<Int> = []
    public private(set) var lastResult: TriggerApplyResult?

    private let now: @MainActor () -> Date
    private let applier: TriggerApplier

    public init(player: PreviewPlayer, applier: TriggerApplier? = nil, now: @escaping @MainActor () -> Date = { Date() }) {
        self.player = player
        self.applier = applier ?? TriggerApplier(output: player.output)
        self.now = now
    }

    public var isSessionActive: Bool { lockedGain != nil }

    /// Starts a session: the gain in use now is held until `endSession()`.
    public func beginSession(named name: String) {
        if !isSessionActive || name != session {
            session = name
            lockedGain = TriggerMapper.clampedGain(player.triggerGain)
            answered = []
        }
    }

    public func endSession() {
        player.stopAll()
        lockedGain = nil
        trial = nil
        played = []
        answered = []
        lastResult = nil
    }

    /// Makes `trial` the current one. Returns a finished skip answer when the
    /// trial is approximate and approximate trials are not allowed.
    @discardableResult
    public func open(_ trial: CalibrationTrial) throws -> CalibrationAnswer? {
        if !isSessionActive { beginSession(named: session) }
        guard !answered.contains(trial.number) else { throw CalibrationError.alreadyAnswered(trial.number) }
        player.stopAll()
        self.trial = trial
        played = []
        lastResult = nil
        if trial.fidelity == .approximate, !allowsApproximateTrials {
            return try record(.skip, feltBoth: false, skipReason: Self.approximateSkipReason)
        }
        return nil
    }

    /// Plays one alternative at the session's gain. A trigger pair sets the
    /// effect on the side it was designed for (the right trigger by default).
    public func play(_ alternative: CalibrationTrial.Alternative) async throws {
        guard let trial, let gain = lockedGain else { throw CalibrationError.noTrial }
        let clip = trial.clip(alternative)
        switch clip.content {
        case let .triggers(document):
            let entry = try document.entry()
            let side = entry.side ?? .right
            let results = await applier.apply(entry.spec, to: [side], gain: gain)
            lastResult = results[side]
            if lastResult?.wasSent == true { played.insert(alternative) }
        default:
            try player.play(clip, mode: .rendered)
            played.insert(alternative)
        }
    }

    /// Releases the triggers between alternatives.
    public func release() { player.stopAll() }

    /// Records the answer for the current trial. A, B and no preference need
    /// both alternatives played and the felt-both confirmation; a skip takes
    /// neither.
    public func answer(_ choice: CalibrationAnswer.Choice, feltBoth: Bool) throws -> CalibrationAnswer {
        guard trial != nil else { throw CalibrationError.noTrial }
        if choice == .skip {
            guard !feltBoth else { throw CalibrationError.skipTakesNoConfirmation }
        } else {
            guard played.count == CalibrationTrial.Alternative.allCases.count else { throw CalibrationError.needsBothAlternatives }
            guard feltBoth else { throw CalibrationError.needsFeltBoth }
        }
        return try record(choice, feltBoth: feltBoth, skipReason: nil)
    }

    private func record(_ choice: CalibrationAnswer.Choice, feltBoth: Bool, skipReason: String?) throws -> CalibrationAnswer {
        guard let trial, let gain = lockedGain else { throw CalibrationError.noTrial }
        player.stopAll()
        let answer = CalibrationAnswer(
            session: session, trial: trial.number, choice: choice, feltBoth: feltBoth,
            host: .init(mode: trial.hostMode), pairSHA256: trial.pairSHA256, fidelity: trial.fidelity,
            gain: Double(gain), controllerModel: player.output.status.name, answeredAt: now(), skipReason: skipReason)
        answered.insert(trial.number)
        self.trial = nil
        played = []
        return answer
    }
}
