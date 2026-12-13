// What Haptic Preview sends back to the Mac: the `.hapticreview` bundle (free
// ratings, trigger sweeps and side-by-side notes) and the calibration answer
// file for one paired trial. The ratings are notes for the owner, not
// calibration results.

public import Foundation

/// The `.hapticreview` capture bundle.
public enum HapticReviewFormat {
    public static let format = "io.github.theisegoria.hapticreview"
    public static let typeIdentifier = "io.github.theisegoria.hapticreview"
    public static let fileExtension = "hapticreview"
    public static let currentVersion = 1
    public static let ratingsPath = "ratings.json"
    public static let sideBySidePath = "side-by-side.json"
    public static let ratingsRole = "ratings"
    public static let sweepRole = "trigger-sweep"
    public static let sideBySideRole = "side-by-side"

    public static func sweepPath(_ index: Int) -> String {
        "sweeps/sweep-" + (index < 10 ? "0" : "") + String(index) + ".json"
    }
}

/// The `studio` object of a `.hapticreview` manifest.
public struct HapticReviewStudio: Sendable, Hashable, Codable {
    /// The controller's product name as GameController reports it.
    public var controllerModel: String
    /// Trigger gain in use when the bundle was written (0…1).
    public var triggerGain: Double
    /// Haptic intensity gain in use when the bundle was written (0…1).
    public var hapticGain: Double
    public var ratingCount: Int
    public var sweepCount: Int
    /// SHA-256 of every clip a rating or sweep refers to, by clip name.
    public var clipHashes: [String: String]

    public init(controllerModel: String, triggerGain: Double, hapticGain: Double, ratingCount: Int, sweepCount: Int,
                clipHashes: [String: String]) {
        self.controllerModel = controllerModel
        self.triggerGain = triggerGain
        self.hapticGain = hapticGain
        self.ratingCount = ratingCount
        self.sweepCount = sweepCount
        self.clipHashes = clipHashes
    }
}

/// One quick rating card.
public struct HapticRating: Sendable, Hashable, Codable, Identifiable {
    public var id: UUID
    public var clipName: String
    /// SHA-256 of the clip file that was played.
    public var clipSHA256: String
    /// `native`, `rendered` or `trigger`.
    public var mode: String
    /// Which Core Haptics player played it (`basic` or `advanced`), when known.
    public var player: String?
    public var triggerGain: Double
    public var hapticGain: Double
    public var controllerModel: String
    public var felt: Bool
    /// 1 (barely) … 5 (strong).
    public var strength: Int
    /// "Feels like it should", 1 (no) … 5 (yes).
    public var match: Int
    public var notes: String
    public var ratedAt: Date

    public init(id: UUID = UUID(), clipName: String, clipSHA256: String, mode: String, player: String? = nil,
                triggerGain: Double, hapticGain: Double, controllerModel: String, felt: Bool, strength: Int, match: Int,
                notes: String = "", ratedAt: Date) {
        self.id = id
        self.clipName = clipName
        self.clipSHA256 = clipSHA256
        self.mode = mode
        self.player = player
        self.triggerGain = triggerGain
        self.hapticGain = hapticGain
        self.controllerModel = controllerModel
        self.felt = felt
        self.strength = min(max(strength, 1), 5)
        self.match = min(max(match, 1), 5)
        self.notes = notes
        self.ratedAt = ratedAt
    }
}

/// One slow trigger pull recorded against a designed effect.
public struct TriggerSweep: Sendable, Hashable, Codable, Identifiable {
    public struct Sample: Sendable, Hashable, Codable {
        /// Seconds since the sweep started.
        public var time: Double
        /// `GCDualSenseAdaptiveTrigger.armPosition`, 0…1.
        public var armPosition: Double
        /// The trigger's analog value as the player pulls it, 0…1.
        public var value: Double
        /// `GCDualSenseAdaptiveTrigger.Status` by name.
        public var status: String

        public init(time: Double, armPosition: Double, value: Double, status: String) {
            self.time = time
            self.armPosition = armPosition
            self.value = value
            self.status = status
        }
    }

    public var id: UUID
    /// `left` or `right`.
    public var side: String
    public var clipName: String
    public var clipSHA256: String
    /// The effect's id inside its trigger document, when it came from one.
    public var effectID: String?
    /// The effect's factory name (`weapon`, `feedback`, …).
    public var effectType: String
    public var triggerGain: Double
    /// Designed resistance per zone (10 zones, 0…1) before gain.
    public var designedResistance: [Double]
    public var controllerModel: String
    public var startedAt: Date
    public var samples: [Sample]

    public init(id: UUID = UUID(), side: String, clipName: String, clipSHA256: String, effectID: String?,
                effectType: String, triggerGain: Double, designedResistance: [Double], controllerModel: String,
                startedAt: Date, samples: [Sample]) {
        self.id = id
        self.side = side
        self.clipName = clipName
        self.clipSHA256 = clipSHA256
        self.effectID = effectID
        self.effectType = effectType
        self.triggerGain = triggerGain
        self.designedResistance = designedResistance
        self.controllerModel = controllerModel
        self.startedAt = startedAt
        self.samples = samples
    }

    public var duration: Double { samples.last?.time ?? 0 }
}

/// One clip of a side-by-side session (iPhone against the Mac).
public struct SideBySideEntry: Sendable, Hashable, Codable, Identifiable {
    public enum Verdict: String, Sendable, Hashable, Codable, CaseIterable {
        case same, different
        case onlyOneWorks = "only one works"
    }

    public var id: UUID
    /// The row of the Mac hardware table this clip belongs to (`Rumble`, `Triggers`, `Haptics`).
    public var row: String
    public var clipName: String
    public var clipSHA256: String
    public var verdict: Verdict
    public var notes: String
    public var recordedAt: Date

    public init(id: UUID = UUID(), row: String, clipName: String, clipSHA256: String, verdict: Verdict, notes: String,
                recordedAt: Date) {
        self.id = id
        self.row = row
        self.clipName = clipName
        self.clipSHA256 = clipSHA256
        self.verdict = verdict
        self.notes = notes
        self.recordedAt = recordedAt
    }
}

/// The answer to one paired calibration trial, written by the phone and read
/// by the Mac studio, which stays the only writer of the session folder.
public struct CalibrationAnswer: Sendable, Hashable, Codable {
    public enum Choice: String, Sendable, Hashable, Codable, CaseIterable {
        case a = "A", b = "B", tie, skip
    }

    public enum Fidelity: String, Sendable, Hashable, Codable {
        /// The host reproduces the stimulus as designed (adaptive-trigger effects).
        case faithful
        /// The host plays a coarser signal than the one designed (sampled actuator clips).
        case approximate
    }

    public struct Host: Sendable, Hashable, Codable {
        public var app: String
        /// `trigger` or `rendered`.
        public var mode: String

        public init(app: String = CalibrationAnswer.hostApp, mode: String) {
            self.app = app
            self.mode = mode
        }
    }

    public static let hostApp = "haptic-preview"
    public static let fileExtension = "json"

    /// The session label typed on the phone (the session folder's name); the
    /// pair hash is what ties the answer to a session.
    public var session: String
    public var trial: Int
    public var choice: Choice
    public var feltBoth: Bool
    public var host: Host
    public var pairSHA256: String
    public var fidelity: Fidelity
    /// Trigger gain held for the whole session (0…1).
    public var gain: Double
    public var controllerModel: String
    public var answeredAt: Date
    /// Why a trial was skipped without being tried, when the host decided it.
    public var skipReason: String?

    public init(session: String, trial: Int, choice: Choice, feltBoth: Bool, host: Host, pairSHA256: String,
                fidelity: Fidelity, gain: Double, controllerModel: String, answeredAt: Date, skipReason: String? = nil) {
        self.session = session
        self.trial = trial
        self.choice = choice
        self.feltBoth = feltBoth
        self.host = host
        self.pairSHA256 = pairSHA256
        self.fidelity = fidelity
        self.gain = gain
        self.controllerModel = controllerModel
        self.answeredAt = answeredAt
        self.skipReason = skipReason
    }

    /// The digest the Mac session stores for a pair: for each file name in
    /// sorted order, the name followed by the file's SHA-256 in hex, all
    /// concatenated and hashed again.
    public static func pairSHA256(files: [String: Data]) -> String {
        var joined = ""
        for name in files.keys.sorted() {
            joined += name + CompanionHash.sha256Hex(files[name] ?? Data())
        }
        return CompanionHash.sha256Hex(Data(joined.utf8))
    }

    /// True when `files` (the pair as it sits in the session folder) is the pair this answer was given for.
    public func matchesPair(files: [String: Data]) -> Bool {
        Self.pairSHA256(files: files) == pairSHA256
    }

    public static func fileName(trial: Int) -> String {
        "answer-" + (trial < 10 ? "0" : "") + String(trial) + ".json"
    }

    public func encoded() throws -> Data { try CaptureBundle.encode(self) }

    public init(data: Data) throws { self = try CaptureBundle.decode(CalibrationAnswer.self, from: data) }
}
