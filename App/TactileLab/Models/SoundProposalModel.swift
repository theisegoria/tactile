import AppKit
import Foundation
import Observation
import Tactile
import UniformTypeIdentifiers

/// Sound to Haptics: decodes a dropped or chosen sound effect once, then
/// re-analyses it whenever a setting changes (debounced, off the main actor)
/// and keeps the proposed pattern, trigger effect and rendered preview.
/// The analysis is the library's (`AudioHapticAnalyzer`); nothing plays.
@MainActor @Observable
final class SoundProposalModel: Identifiable {
    enum Phase: Equatable {
        case decoding
        case analysing
        case ready
        case failed(String)
    }

    let url: URL
    var settings = AudioHapticSettings() { didSet { if settings != oldValue { schedule(debounce: true) } } }
    private(set) var phase: Phase = .decoding
    private(set) var analysis: AudioHapticAnalysis?
    private(set) var pattern: HapticPattern?
    private(set) var trigger: TriggerDocumentEntry?
    private(set) var preview: HapticPreview?
    /// When the current step began and how long it should take (for the ETA).
    private(set) var stepStarted = Date()
    private(set) var stepEstimate: Double = 0.5
    /// Called once, when the first analysis is ready.
    @ObservationIgnored var onFirstAnalysis: (() -> Void)?

    @ObservationIgnored private var clip: DecodedAudioClip?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var announced = false
    /// Seconds of analysis per second of audio, from the last run (ETA).
    private static var secondsPerAudioSecond = 0.03

    init(url: URL) { self.url = url }

    var name: String { url.deletingPathExtension().lastPathComponent }
    var isWorking: Bool { phase == .decoding || phase == .analysing }

    /// Seconds left in the current step (never negative).
    func remaining(at now: Date) -> Double { max(0, stepEstimate - now.timeIntervalSince(stepStarted)) }

    func start() { schedule(debounce: false) }

    func cancel() {
        task?.cancel(); task = nil
        if isWorking { phase = analysis == nil ? .failed(String(localized: "Analysis cancelled.")) : .ready }
    }

    private func schedule(debounce: Bool) {
        task?.cancel()
        let url = url, settings = settings, cached = clip
        task = Task { [weak self] in
            if debounce { try? await Task.sleep(for: .milliseconds(200)) }
            guard !Task.isCancelled, let self else { return }
            var decoded = cached
            if decoded == nil {
                self.begin(.decoding, estimate: 0.3)
                do {
                    decoded = try await Task.detached(priority: .userInitiated) { try AudioHapticAnalyzer.decode(contentsOf: url) }.value
                } catch {
                    self.phase = .failed(String(localized: "Tactile Lab could not read this sound: \(error.localizedDescription)"))
                    return
                }
                guard !Task.isCancelled else { return }
                self.clip = decoded
            }
            guard let decoded, decoded.frameCount > 0 else {
                self.phase = .failed(String(localized: "The sound file is empty."))
                return
            }
            let seconds = Double(decoded.frameCount) / max(1, decoded.sampleRate)
            self.begin(.analysing, estimate: seconds * Self.secondsPerAudioSecond)
            let started = Date()
            let name = self.name
            let result = await Task.detached(priority: .userInitiated) { () -> (AudioHapticAnalysis, HapticPattern, TriggerDocumentEntry?, HapticPreview?) in
                let a = AudioHapticAnalyzer.analyze(decoded, settings: settings)
                let p = a.proposedPattern(name: name)
                return (a, p, a.proposedTrigger(id: Self.fileSafe(name), name: name), try? HapticPatternRenderer.renderOffline(p))
            }.value
            guard !Task.isCancelled else { return }
            Self.secondsPerAudioSecond = max(0.001, Date().timeIntervalSince(started) / max(0.1, seconds))
            (self.analysis, self.pattern, self.trigger, self.preview) = result
            self.phase = .ready
            if !self.announced { self.announced = true; self.onFirstAnalysis?() }
        }
    }

    private func begin(_ phase: Phase, estimate: Double) {
        self.phase = phase
        stepStarted = Date()
        stepEstimate = estimate
    }

    nonisolated static func fileSafe(_ name: String) -> String {
        let id = name.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
        let collapsed = String(id).split(separator: "-").joined(separator: "-")
        return collapsed.isEmpty ? "proposed" : collapsed
    }

    // MARK: Saving

    /// The proposal as a file: the pattern plus the muted source track, so it
    /// reopens in the Composer with the waveform.
    var patternWithSource: HapticPattern? {
        guard var p = pattern else { return nil }
        p.tracks.append(HapticPatternTrack(id: ComposerDocument.sourceTrackID, name: "Source audio", isMuted: true,
                                           events: [HapticPatternEvent(id: "source", time: 0, .audio(HapticAudioClip(path: url.path)))]))
        return p
    }

    var triggerDocument: TriggerDocument? {
        trigger.map { TriggerDocument(name: name, effects: [$0]) }
    }

    /// Asks where to save the pattern; returns false when cancelled.
    func savePattern() throws -> Bool {
        guard let p = patternWithSource else { return false }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.tactilePattern]
        panel.nameFieldStringValue = "\(name).\(HapticPattern.fileExtension)"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let target = panel.url else { return false }
        try p.write(to: target)
        return true
    }

    func saveTrigger() throws -> Bool {
        guard let d = triggerDocument else { return false }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.tactileTrigger]
        panel.nameFieldStringValue = "\(name).\(TriggerDocument.fileExtension)"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let target = panel.url else { return false }
        try d.write(to: target)
        return true
    }
}

enum SoundFiles {
    /// Extensions the analysis accepts (AVAudioFile decodes them offline).
    static let extensions: Set<String> = ["wav", "wave", "caf", "aif", "aiff", "aifc", "mp3", "m4a", "aac"]

    static func isSound(_ url: URL) -> Bool { extensions.contains(url.pathExtension.lowercased()) }

    @MainActor static func choose() -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.allowsMultipleSelection = false
        panel.message = String(localized: "Choose a sound effect to turn into haptics (wav, caf, aiff or mp3).")
        return panel.runModal() == .OK ? panel.url : nil
    }
}
