// Free ratings, trigger sweeps and side-by-side notes: kept in one file in the
// app's Documents folder and exported as a `.hapticreview` capture bundle.
// They are notes for the owner, not calibration results.

public import Foundation
public import TactileCore
public import CompanionFormat

/// Everything the review bundle carries.
public struct ReviewLibrary: Sendable, Hashable, Codable {
    public var ratings: [HapticRating] = []
    public var sweeps: [TriggerSweep] = []
    public var sideBySide: [SideBySideEntry] = []

    public init() {}

    public var isEmpty: Bool { ratings.isEmpty && sweeps.isEmpty && sideBySide.isEmpty }

    /// The newest rating of the clip with this hash.
    public func lastRating(clipSHA256: String) -> HapticRating? {
        ratings.last { $0.clipSHA256 == clipSHA256 }
    }

    /// Hash of every clip a record refers to, by clip name.
    public var clipHashes: [String: String] {
        var hashes: [String: String] = [:]
        for rating in ratings { hashes[rating.clipName] = rating.clipSHA256 }
        for sweep in sweeps { hashes[sweep.clipName] = sweep.clipSHA256 }
        for entry in sideBySide { hashes[entry.clipName] = entry.clipSHA256 }
        return hashes
    }
}

/// What the bundle writer needs to know about the phone and the app.
public struct ReviewContext: Sendable, Hashable {
    public var app: CaptureManifest.App
    public var device: CaptureManifest.Device
    public var controllerModel: String
    public var triggerGain: Double
    public var hapticGain: Double
    public var notes: String?

    public init(app: CaptureManifest.App, device: CaptureManifest.Device, controllerModel: String, triggerGain: Double,
                hapticGain: Double, notes: String? = nil) {
        self.app = app
        self.device = device
        self.controllerModel = controllerModel
        self.triggerGain = triggerGain
        self.hapticGain = hapticGain
        self.notes = notes
    }
}

public enum ReviewBundle {
    /// Writes `library` as a `.hapticreview` bundle at `url` (which must not exist).
    public static func write(_ library: ReviewLibrary, context: ReviewContext, captureId: UUID = UUID(), createdAt: Date = Date(),
                             to url: URL, protectFiles: Bool = false) throws {
        var payloads = [CaptureBundle.Payload(path: HapticReviewFormat.ratingsPath, role: HapticReviewFormat.ratingsRole,
                                              data: try CaptureBundle.encode(library.ratings))]
        for (index, sweep) in library.sweeps.enumerated() {
            payloads.append(.init(path: HapticReviewFormat.sweepPath(index + 1), role: HapticReviewFormat.sweepRole,
                                  data: try CaptureBundle.encode(sweep)))
        }
        if !library.sideBySide.isEmpty {
            payloads.append(.init(path: HapticReviewFormat.sideBySidePath, role: HapticReviewFormat.sideBySideRole,
                                  data: try CaptureBundle.encode(library.sideBySide)))
        }
        let manifest = CaptureManifest(
            format: HapticReviewFormat.format, formatVersion: HapticReviewFormat.currentVersion, captureId: captureId,
            createdAt: createdAt, app: context.app, device: context.device,
            clock: .init(source: "ProcessInfo.systemUptime", unit: "s"), files: [], notes: context.notes)
        let studio = HapticReviewStudio(
            controllerModel: context.controllerModel, triggerGain: context.triggerGain, hapticGain: context.hapticGain,
            ratingCount: library.ratings.count, sweepCount: library.sweeps.count, clipHashes: library.clipHashes)
        try CaptureBundle.write(manifest: manifest, studio: studio, payloads: payloads, to: url, protectFiles: protectFiles)
    }

    /// Validates a bundle (format, version, sizes and hashes) and reads it back.
    public static func read(_ url: URL) throws -> (manifest: CaptureManifest, studio: HapticReviewStudio, library: ReviewLibrary) {
        let manifest = try CaptureBundle.validate(at: url, format: HapticReviewFormat.format,
                                                  maximumVersion: HapticReviewFormat.currentVersion)
        let studio = try CaptureBundle.studio(HapticReviewStudio.self, at: url)
        var library = ReviewLibrary()
        for file in manifest.files {
            let data = try Data(contentsOf: url.appendingPathComponent(file.path))
            switch file.role {
            case HapticReviewFormat.ratingsRole: library.ratings = try CaptureBundle.decode([HapticRating].self, from: data)
            case HapticReviewFormat.sweepRole: library.sweeps.append(try CaptureBundle.decode(TriggerSweep.self, from: data))
            case HapticReviewFormat.sideBySideRole:
                library.sideBySide = try CaptureBundle.decode([SideBySideEntry].self, from: data)
            default: break
            }
        }
        return (manifest, studio, library)
    }
}

// MARK: Trigger sweeps

/// Where sweep samples come from: the live trigger, or a recorded sweep
/// replayed at its own timestamps.
@MainActor
public protocol TriggerSweepSource: AnyObject {
    /// Starts delivering samples for `side`; `time` counts from the start.
    func start(side: TriggerSide, onSample: @escaping @MainActor (TriggerSweep.Sample) -> Void)
    func stop()
}

/// Samples from a DualSense trigger at the controller's input rate.
@MainActor
public final class LiveTriggerSweepSource: TriggerSweepSource {
    private let output: LiveControllerOutput
    private var side: TriggerSide?

    public init(output: LiveControllerOutput) {
        self.output = output
    }

    public func start(side: TriggerSide, onSample: @escaping @MainActor (TriggerSweep.Sample) -> Void) {
        stop()
        self.side = side
        let origin = ProcessInfo.processInfo.systemUptime
        output.observeTrigger(side) { readback in
            onSample(.init(time: ProcessInfo.processInfo.systemUptime - origin, armPosition: Double(readback.armPosition),
                           value: Double(readback.value), status: readback.status))
        }
    }

    public func stop() {
        if let side { output.observeTrigger(side, handler: nil) }
        side = nil
    }
}

/// Replays a recorded sweep through the same path as the live trigger.
@MainActor
public final class ReplayTriggerSweepSource: TriggerSweepSource {
    public let sweep: TriggerSweep
    private let sleep: @Sendable (Double) async -> Void
    public private(set) var task: Task<Void, Never>?

    public init(sweep: TriggerSweep, sleep: @escaping @Sendable (Double) async -> Void = TriggerApplier.taskSleep) {
        self.sweep = sweep
        self.sleep = sleep
    }

    /// Reads the first sweep of a `.hapticreview` bundle.
    public convenience init(bundle url: URL, sleep: @escaping @Sendable (Double) async -> Void = TriggerApplier.taskSleep) throws {
        guard let sweep = try ReviewBundle.read(url).library.sweeps.first else {
            throw ClipLoadError(file: url.lastPathComponent, message: "the bundle holds no trigger sweep")
        }
        self.init(sweep: sweep, sleep: sleep)
    }

    public func start(side: TriggerSide, onSample: @escaping @MainActor (TriggerSweep.Sample) -> Void) {
        stop()
        let samples = sweep.samples
        let sleep = sleep
        task = Task { @MainActor in
            var now = 0.0
            for sample in samples {
                await sleep(sample.time - now)
                if Task.isCancelled { return }
                now = sample.time
                onSample(sample)
            }
        }
    }

    public func stop() {
        task?.cancel()
        task = nil
    }
}

/// Collects one sweep from a source.
@MainActor
public final class SweepRecorder {
    public private(set) var samples: [TriggerSweep.Sample] = []
    public private(set) var isRecording = false
    /// Called after each sample, for the live bar.
    public var onSample: (@MainActor (TriggerSweep.Sample) -> Void)?
    /// Longest sweep kept, in samples (about four minutes at 250 Hz).
    public static let maximumSamples = 60_000

    private let source: any TriggerSweepSource
    private var header: TriggerSweep?

    public init(source: any TriggerSweepSource) {
        self.source = source
    }

    /// Starts recording a pull of `side` against `spec` (the designed effect).
    /// `clipSHA256` is empty for one of Tactile's presets, which has no file.
    public func start(side: TriggerSide, clipName: String, clipSHA256: String, effectID: String?, spec: TriggerEffectSpec,
                      gain: Float, controllerModel: String, startedAt: Date = Date()) {
        samples = []
        isRecording = true
        header = TriggerSweep(side: side.rawValue, clipName: clipName, clipSHA256: clipSHA256, effectID: effectID,
                              effectType: spec.typeName, triggerGain: Double(gain),
                              designedResistance: spec.curve.zoneResistance, controllerModel: controllerModel,
                              startedAt: startedAt, samples: [])
        source.start(side: side) { [weak self] sample in
            guard let self, self.isRecording, self.samples.count < Self.maximumSamples else { return }
            self.samples.append(sample)
            self.onSample?(sample)
        }
    }

    /// Stops and returns the sweep, or nil when nothing was recorded.
    public func finish() -> TriggerSweep? {
        source.stop()
        isRecording = false
        guard var sweep = header, !samples.isEmpty else { return nil }
        sweep.samples = samples
        header = nil
        return sweep
    }
}
