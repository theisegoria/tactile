// The app's state: the controller output, the clips on this phone, the review
// library and the calibration host. All playback, mapping and file logic is
// in HapticPreviewKit; this class only connects it to the screens.

import Foundation
import Observation
import CompanionFormat
import HapticPreviewKit
import TactileCore
import TactileHaptics

@MainActor
@Observable
final class AppModel {
    /// True when the app runs on the recording output and replayed trigger
    /// data: in the simulator, or when launched with `-replay`.
    let isReplay: Bool
    let output: any ControllerOutput
    let player: PreviewPlayer
    let store: ClipStore
    let calibration: CalibrationHost
    let remotePlay: RemotePlayHandler
    private let recorder: SweepRecorder
    private let applier: TriggerApplier
    private let defaults: UserDefaults

    private(set) var status: ControllerStatus
    private(set) var libraryIndex: HapticLibraryIndex?
    private(set) var libraryClips: [LoadedClip] = []
    private(set) var importedClips: [LoadedClip] = []
    private(set) var macClips: [LoadedClip] = []
    private(set) var loadErrors: [ClipLoadError] = []
    private(set) var review: ReviewLibrary
    private(set) var lastReport: PlaybackReport?
    private(set) var triggerResults: [TriggerSide: TriggerApplyResult] = [:]
    private(set) var readbacks: [TriggerSide: TriggerReadback] = [:]
    private(set) var sweepSamples: [TriggerSweep.Sample] = []
    private(set) var isRecordingSweep = false
    private(set) var storageBytes = 0
    private(set) var outputCallCount = 0
    private(set) var lastAnswerURL: URL?
    private(set) var lastExportURL: URL?
    var message: String?

    var triggerGain: Float {
        didSet {
            triggerGain = TriggerMapper.clampedGain(triggerGain)
            player.triggerGain = triggerGain
            defaults.set(triggerGain, forKey: Keys.triggerGain)
        }
    }
    var hapticGain: Float {
        didSet {
            player.hapticGain = hapticGain
            defaults.set(hapticGain, forKey: Keys.hapticGain)
        }
    }
    var preferAdvancedPlayer: Bool {
        didSet {
            player.preferAdvancedPlayer = preferAdvancedPlayer
            defaults.set(preferAdvancedPlayer, forKey: Keys.advancedPlayer)
        }
    }
    var allowsApproximateTrials: Bool {
        didSet {
            calibration.allowsApproximateTrials = allowsApproximateTrials
            defaults.set(allowsApproximateTrials, forKey: Keys.approximateTrials)
        }
    }
    var hasSeenFirstRun: Bool {
        didSet { defaults.set(hasSeenFirstRun, forKey: Keys.firstRun) }
    }

    private enum Keys {
        static let triggerGain = "triggerGain"
        static let hapticGain = "hapticGain"
        static let advancedPlayer = "preferAdvancedPlayer"
        static let approximateTrials = "allowsApproximateTrials"
        static let firstRun = "hasSeenFirstRun"
    }

    init(arguments: [String] = ProcessInfo.processInfo.arguments, defaults: UserDefaults = .standard) {
        #if targetEnvironment(simulator)
        let replay = true
        #else
        let replay = arguments.contains("-replay")
        #endif
        isReplay = replay
        self.defaults = defaults
        if arguments.contains("-resetState") {
            for key in [Keys.triggerGain, Keys.hapticGain, Keys.advancedPlayer, Keys.approximateTrials, Keys.firstRun] {
                defaults.removeObject(forKey: key)
            }
        }
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        store = ClipStore(root: documents)
        if arguments.contains("-resetState") { try? store.deleteAll() }

        let source: any TriggerSweepSource
        if replay {
            let recording = RecordingControllerOutput()
            output = recording
            let fixture = Bundle.main.url(forResource: "replay", withExtension: HapticReviewFormat.fileExtension)
            if let fixture, let replaySource = try? ReplayTriggerSweepSource(bundle: fixture) {
                source = replaySource
            } else {
                source = ReplayTriggerSweepSource(sweep: TriggerSweep(
                    side: "right", clipName: "", clipSHA256: "", effectID: nil, effectType: "off", triggerGain: 0,
                    designedResistance: [], controllerModel: "", startedAt: Date(), samples: []))
            }
        } else {
            let live = LiveControllerOutput()
            output = live
            source = LiveTriggerSweepSource(output: live)
        }
        player = PreviewPlayer(output: output)
        applier = TriggerApplier(output: output)
        calibration = CalibrationHost(player: player)
        remotePlay = RemotePlayHandler(store: store, player: player)
        recorder = SweepRecorder(source: source)
        status = output.status
        review = store.loadReview()

        triggerGain = defaults.object(forKey: Keys.triggerGain) as? Float ?? TriggerMapper.defaultGain
        hapticGain = defaults.object(forKey: Keys.hapticGain) as? Float ?? 1
        preferAdvancedPlayer = defaults.bool(forKey: Keys.advancedPlayer)
        allowsApproximateTrials = defaults.bool(forKey: Keys.approximateTrials)
        hasSeenFirstRun = defaults.bool(forKey: Keys.firstRun) || arguments.contains("-skipFirstRun")
        player.triggerGain = triggerGain
        player.hapticGain = hapticGain
        player.preferAdvancedPlayer = preferAdvancedPlayer
        calibration.allowsApproximateTrials = allowsApproximateTrials

        output.onStatusChange = { [weak self] in self?.controllerChanged() }
        recorder.onSample = { [weak self] sample in self?.sweepSamples.append(sample) }
        loadBundledLibrary()
        reloadStoredClips()
    }

    // MARK: Controller

    private func controllerChanged() {
        let wasConnected = status.isConnected
        status = output.status
        // Losing the controller ends the clip; nothing resumes when it returns.
        if wasConnected != status.isConnected { stopAll() }
    }

    func refreshReadbacks() {
        for side in TriggerSide.allCases {
            readbacks[side] = output.triggerReadback(side)
        }
        outputCallCount = (output as? RecordingControllerOutput)?.calls.count ?? 0
    }

    /// Both triggers off, haptics stopped, any clip or sweep ended.
    func stopAll() {
        if isRecordingSweep { _ = recorder.finish(); isRecordingSweep = false }
        player.stopAll()
        triggerResults = [:]
        refreshReadbacks()
    }

    func testBuzz(_ side: HapticSide) {
        run { try self.player.testBuzz(side) }
    }

    // MARK: Library

    private func loadBundledLibrary() {
        guard let folder = Bundle.main.url(forResource: "Library", withExtension: nil) else {
            loadErrors.append(ClipLoadError(file: "Library", message: "the bundled library is missing from this build"))
            return
        }
        do {
            let loaded = try ClipLoader.loadLibrary(at: folder)
            libraryIndex = loaded.index
            libraryClips = loaded.clips
        } catch let error as ClipLoadError {
            loadErrors.append(error)
        } catch {
            loadErrors.append(ClipLoadError(file: "Library", message: "\(error)"))
        }
    }

    func reloadStoredClips() {
        let imported = store.clips(in: store.imported)
        let fromMac = store.clips(in: store.fromMac)
        importedClips = imported.clips
        macClips = fromMac.clips
        loadErrors = loadErrors.filter { $0.file == "Library" } + imported.errors + fromMac.errors
        storageBytes = store.bytesUsed()
    }

    var allClips: [LoadedClip] { libraryClips + importedClips + macClips }

    func libraryEntry(for clip: LoadedClip) -> HapticLibraryIndex.Entry? {
        libraryIndex?.entries.first { $0.file == clip.id }
    }

    /// Trigger effects from every loaded trigger document, plus Tactile's presets.
    var triggerChoices: [TriggerChoice] {
        var choices = TriggerPreset.allCases.filter { $0 != .off }.map {
            TriggerChoice(id: "preset/" + $0.rawValue, title: $0.displayName, group: "Tactile presets", spec: $0.spec,
                          clip: nil, effectID: nil)
        }
        for clip in allClips {
            guard case let .triggers(document) = clip.content else { continue }
            for entry in document.effects {
                choices.append(TriggerChoice(id: clip.id + "/" + entry.id, title: entry.name, group: document.name,
                                             spec: entry.spec, clip: clip, effectID: entry.id))
            }
        }
        return choices
    }

    /// Copies files, folders or zipped folders chosen in Files into the app.
    func importItems(_ urls: [URL]) {
        var failures: [String] = []
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                try store.importItem(at: url)
            } catch {
                failures.append("\(url.lastPathComponent): \(error)")
            }
        }
        reloadStoredClips()
        message = failures.isEmpty ? nil : failures.joined(separator: "\n")
    }

    // MARK: Playback

    func play(_ clip: LoadedClip, mode: PlaybackMode, loop: Bool = false) {
        run {
            self.lastReport = try self.player.play(clip, mode: mode, loop: loop)
            self.refreshReadbacks()
        }
    }

    var isPlaying: Bool { player.isPlaying }

    func envelope(of clip: LoadedClip) -> HapticPreview? {
        try? ClipLoader.render(clip)
    }

    // MARK: Triggers

    func applyTrigger(_ spec: TriggerEffectSpec, sides: [TriggerSide]) async {
        let gain = calibration.lockedGain ?? triggerGain
        let results = await applier.apply(spec, to: sides, gain: gain)
        for (side, result) in results { triggerResults[side] = result }
        refreshReadbacks()
    }

    func startSweep(_ choice: TriggerChoice, side: TriggerSide) {
        sweepSamples = []
        isRecordingSweep = true
        let clip = choice.clip
        recorder.start(side: side, clipName: clip?.name ?? choice.title, clipSHA256: clip?.sha256 ?? "",
                       effectID: choice.effectID, spec: choice.spec, gain: calibration.lockedGain ?? triggerGain,
                       controllerModel: status.name)
    }

    func finishSweep() {
        isRecordingSweep = false
        guard let sweep = recorder.finish() else {
            message = "No trigger movement was recorded."
            return
        }
        review.sweeps.append(sweep)
        saveReview()
    }

    // MARK: Ratings and export

    func rate(_ clip: LoadedClip, mode: String, felt: Bool, strength: Int, match: Int, notes: String) {
        review.ratings.append(HapticRating(
            clipName: clip.name, clipSHA256: clip.sha256, mode: mode, player: lastReport?.playback?.player.rawValue,
            triggerGain: Double(triggerGain), hapticGain: Double(hapticGain), controllerModel: status.name, felt: felt,
            strength: strength, match: match, notes: notes, ratedAt: Date()))
        saveReview()
    }

    func record(_ entry: SideBySideEntry) {
        review.sideBySide.append(entry)
        saveReview()
    }

    private func saveReview() {
        run { try self.store.saveReview(self.review) }
        storageBytes = store.bytesUsed()
    }

    private var appDescription: CaptureManifest.App {
        let info = Bundle.main.infoDictionary ?? [:]
        return CaptureManifest.App(name: "Haptic Preview", version: info["CFBundleShortVersionString"] as? String ?? "0",
                                   build: info["CFBundleVersion"] as? String ?? "0")
    }

    func exportReview() {
        run {
            let context = ReviewContext(app: self.appDescription,
                                        device: DeviceDescription.current(hasDualSense: self.status.isConnected),
                                        controllerModel: self.status.name, triggerGain: Double(self.triggerGain),
                                        hapticGain: Double(self.hapticGain))
            self.lastExportURL = try self.store.exportReview(self.review, context: context)
            self.storageBytes = self.store.bytesUsed()
        }
    }

    var sideBySideNote: String {
        SideBySide.note(review.sideBySide, controllerModel: status.name, phoneModel: DeviceDescription.modelIdentifier, date: Date())
    }

    // MARK: Calibration

    func openPair(_ url: URL, session: String) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        run {
            self.calibration.beginSession(named: session)
            let stored = try self.store.importPair(from: url, session: session)
            let trial = try CalibrationTrial.load(folder: stored)
            if let skipped = try self.calibration.open(trial) {
                self.lastAnswerURL = try self.store.save(skipped)
                self.message = "Trial \(trial.number) skipped. " + CalibrationHost.approximateSkipReason
            }
        }
    }

    func playAlternative(_ alternative: CalibrationTrial.Alternative) async {
        do {
            try await calibration.play(alternative)
        } catch {
            message = "\(error)"
        }
        refreshReadbacks()
    }

    func answer(_ choice: CalibrationAnswer.Choice, feltBoth: Bool) {
        run { self.lastAnswerURL = try self.store.save(try self.calibration.answer(choice, feltBoth: feltBoth)) }
    }

    func endCalibration() {
        calibration.endSession()
        refreshReadbacks()
    }

    // MARK: Settings

    func deleteAll() {
        stopAll()
        calibration.endSession()
        run { try self.store.deleteAll() }
        review = ReviewLibrary()
        lastAnswerURL = nil
        lastExportURL = nil
        reloadStoredClips()
    }

    private func run(_ work: () throws -> Void) {
        do {
            try work()
        } catch {
            message = "\(error)"
        }
    }
}

/// One effect offered on the Trigger screen.
struct TriggerChoice: Identifiable, Hashable {
    var id: String
    var title: String
    var group: String
    var spec: TriggerEffectSpec
    var clip: LoadedClip?
    var effectID: String?

    static func == (lhs: TriggerChoice, rhs: TriggerChoice) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}
