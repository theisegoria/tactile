import AVFAudio
import CoreAudio
import Foundation
import Observation

/// The Lab's UI sound cues. Each plays `Resources/Sounds/<rawValue>.caf`
/// (or `.wav`) from the app bundle; a missing file is a silent no-op.
enum AppSoundCue: String, CaseIterable, Sendable {
    case controllerConnected, controllerDisconnected, patternSaved, exportComplete, profileApplied, error
    /// Sound to Haptics finished its first analysis of a dropped sound.
    case analysisComplete
}

/// Plays a prepared file on the Mac's default output. Real players open an
/// audio device; tests and previews use `SilentSoundPlayer` or a recorder.
@MainActor protocol AppSoundPlayer: AnyObject {
    func play(_ url: URL, volume: Float)
}

/// Plays nothing (tests, previews).
@MainActor final class SilentSoundPlayer: AppSoundPlayer {
    func play(_ url: URL, volume: Float) {}
}

/// `AVAudioPlayer`s prepared once per file, so a cue starts with low latency.
/// They render to the system default output only (never a chosen device).
@MainActor final class PreparedSoundPlayer: AppSoundPlayer {
    private var players: [URL: AVAudioPlayer] = [:]
    private var failed: Set<URL> = []

    /// Loads and prepares the files up front (no device is opened until a play).
    func preload(_ urls: [URL]) { for url in urls { _ = player(for: url) } }

    private func player(for url: URL) -> AVAudioPlayer? {
        if let p = players[url] { return p }
        guard !failed.contains(url), let p = try? AVAudioPlayer(contentsOf: url) else {
            failed.insert(url)  // unreadable: stay silent, and quiet, from now on
            return nil
        }
        p.prepareToPlay()
        players[url] = p
        return p
    }

    func play(_ url: URL, volume: Float) {
        guard let p = player(for: url) else { return }
        p.volume = volume
        p.currentTime = 0
        p.play()
    }
}

/// UI sound effects for Tactile Lab (never used by the library).
///
/// A cue plays only when every gate is open:
/// - "Play sound effects" is on (default on). When the system's "Play user
///   interface sound effects" is off, the Lab stays silent unless the user
///   turned sounds on explicitly in Settings.
/// - Nothing is capturing system audio or playing on the controller
///   (`isSilenced`): the capture would pick the cue up, and a cue during a
///   pattern, trigger or speaker test muddles what is being judged.
/// - The default output is not the controller's own audio device.
/// - The same cue did not play in the last 80 ms.
@MainActor @Observable final class AppSounds {
    /// The app's instance. Silent inside the unit-test host, so tests never open an audio device.
    static let shared = AppSounds(player: LabEnvironment.isUnitTesting ? SilentSoundPlayer() : PreparedSoundPlayer())

    static let enabledKey = "playSoundEffects"
    static let explicitKey = "playSoundEffectsExplicit"
    static let volumeKey = "soundEffectsVolume"
    static let defaultVolume = 0.6
    static let debounce: Duration = .milliseconds(80)

    @ObservationIgnored let player: any AppSoundPlayer
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let bundle: Bundle
    @ObservationIgnored private let clock: @MainActor () -> ContinuousClock.Instant
    @ObservationIgnored var systemUISoundsEnabled: @MainActor () -> Bool
    @ObservationIgnored var defaultOutputIsController: @MainActor () -> Bool
    /// Why cues are held back right now (set by the session), or nil.
    @ObservationIgnored var isSilenced: @MainActor () -> Bool = { false }
    @ObservationIgnored private var lastPlayed: [AppSoundCue: ContinuousClock.Instant] = [:]

    init(player: any AppSoundPlayer, defaults: UserDefaults = .standard, bundle: Bundle = .main,
         clock: @escaping @MainActor () -> ContinuousClock.Instant = { .now },
         systemUISoundsEnabled: @escaping @MainActor () -> Bool = AppSounds.readSystemUISoundsEnabled,
         defaultOutputIsController: @escaping @MainActor () -> Bool = AppSounds.defaultOutputLooksLikeController) {
        self.player = player
        self.defaults = defaults
        self.bundle = bundle
        self.clock = clock
        self.systemUISoundsEnabled = systemUISoundsEnabled
        self.defaultOutputIsController = defaultOutputIsController
        defaults.register(defaults: [Self.enabledKey: true, Self.explicitKey: false, Self.volumeKey: Self.defaultVolume])
    }

    // MARK: Settings

    var isEnabled: Bool {
        get { access(keyPath: \.isEnabled); return defaults.bool(forKey: Self.enabledKey) }
        set {
            withMutation(keyPath: \.isEnabled) {
                defaults.set(newValue, forKey: Self.enabledKey)
                defaults.set(true, forKey: Self.explicitKey)  // the user chose; overrides the system setting
            }
        }
    }

    var volume: Double {
        get { access(keyPath: \.volume); return min(max(defaults.double(forKey: Self.volumeKey), 0), 1) }
        set { withMutation(keyPath: \.volume) { defaults.set(min(max(newValue, 0), 1), forKey: Self.volumeKey) } }
    }

    /// True when the system setting is off and the user has not overridden it.
    var followsSystemSilence: Bool { !systemUISoundsEnabled() && !defaults.bool(forKey: Self.explicitKey) }

    /// Whether a cue would play now if nothing else were holding it back.
    var isAudible: Bool { isEnabled && !followsSystemSilence && volume > 0 }

    // MARK: Files

    /// The bundled file for `cue` (`Sounds/<cue>.caf`, else `.wav`), or nil when missing.
    func url(for cue: AppSoundCue) -> URL? {
        for ext in ["caf", "wav"] {
            if let u = bundle.url(forResource: cue.rawValue, withExtension: ext, subdirectory: "Sounds") { return u }
            if let u = bundle.url(forResource: cue.rawValue, withExtension: ext) { return u }
        }
        return nil
    }

    /// Cues with no bundled file.
    var missingCues: [AppSoundCue] { AppSoundCue.allCases.filter { url(for: $0) == nil } }

    /// Loads the bundled files ahead of the first cue.
    func preload() {
        (player as? PreparedSoundPlayer)?.preload(AppSoundCue.allCases.compactMap(url(for:)))
    }

    // MARK: Playing

    /// Plays `cue` if every gate is open. Returns whether it was handed to the player.
    @discardableResult
    func play(_ cue: AppSoundCue) -> Bool {
        guard isAudible, !isSilenced(), !defaultOutputIsController() else { return false }
        let now = clock()
        if let last = lastPlayed[cue], now - last < Self.debounce { return false }
        guard let url = url(for: cue) else { return false }
        lastPlayed[cue] = now
        player.play(url, volume: Float(volume))
        return true
    }

    // MARK: System state

    /// The system's "Play user interface sound effects" (global domain
    /// `com.apple.sound.uiaudio.enabled`; absent means on).
    static func readSystemUISoundsEnabled() -> Bool {
        let global = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)
        guard let value = global?["com.apple.sound.uiaudio.enabled"] else { return true }
        return (value as? NSNumber)?.boolValue ?? true
    }

    /// True when the default output device is a DualSense's own audio
    /// function (USB), so a cue would come out of the pad's speaker.
    static func defaultOutputLooksLikeController() -> Bool {
        var device = AudioObjectID(0)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != 0 else { return false }
        var name: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        address.mSelector = kAudioObjectPropertyName
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &name) == noErr,
              let text = name?.takeRetainedValue() as String? else { return false }
        return text.localizedCaseInsensitiveContains("DualSense") || text.localizedCaseInsensitiveContains("Wireless Controller")
    }
}
