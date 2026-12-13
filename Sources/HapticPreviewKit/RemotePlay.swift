// The phone's side of "Play on iPhone": a clip arrives from a paired Mac as a
// file name and its bytes, is kept under "From Mac", and plays at once
// through the same loader and player as a local clip. This file does not
// touch the network; the local link calls it when a play event arrives.

public import Foundation
public import TactileCore

@MainActor
public final class RemotePlayHandler {
    public let store: ClipStore
    public let player: PreviewPlayer
    /// Called after a clip from the Mac has started, so the library can refresh.
    public var onPlayed: (@MainActor (LoadedClip, PlaybackReport) -> Void)?

    public init(store: ClipStore, player: PreviewPlayer) {
        self.store = store
        self.player = player
    }

    /// What a play request did: a haptic clip played, or a trigger effect was set.
    public enum Outcome: Sendable {
        case played(LoadedClip, PlaybackReport)
        case trigger(LoadedClip, TriggerSide, TriggerMapping)
    }

    /// Stores `files` (the clip first, then anything it refers to, such as a
    /// sampled clip's WAV) and plays the first one in its default mode. A
    /// trigger document sets its first effect on the side it was designed for.
    @discardableResult
    public func play(files: [(name: String, data: Data)]) throws -> Outcome {
        guard let first = files.first else { throw ClipLoadError(file: "", message: "the play request carried no file") }
        // Siblings go in first so a sampled pattern finds its audio.
        for file in files.dropFirst() { _ = try store.storeFromMac(name: file.name, data: file.data) }
        let url = try store.storeFromMac(name: first.name, data: first.data)
        let clip = try ClipLoader.load(url, id: "From Mac/" + first.name)
        if case let .triggers(document) = clip.content {
            let entry = try document.entry()
            let side = entry.side ?? .right
            let mapping = TriggerMapper.map(entry.spec, gain: player.triggerGain)
            if let command = mapping.command { player.output.setTrigger(side, command) }
            return .trigger(clip, side, mapping)
        }
        guard let mode = clip.playbackModes.first else {
            throw ClipLoadError(file: first.name, message: "this file has nothing to play")
        }
        let report = try player.play(clip, mode: mode)
        onPlayed?(clip, report)
        return .played(clip, report)
    }
}
