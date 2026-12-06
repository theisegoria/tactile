import AppKit
import Foundation
import Observation
import Tactile

/// Editing state for the Composer: the document, selection, view settings and
/// undo. Every document change goes through `edit`, which registers the prior
/// document with the window's UndoManager (whole-value snapshots; documents
/// are small).
@MainActor @Observable
final class ComposerModel {
    private(set) var document = ComposerDocument.example
    private(set) var mix = ComposerMix()
    /// Every selected event (multi-select with ⌘- or ⇧-click, ⌘A).
    var selectedIDs: Set<UUID> = []
    /// The event the inspector shows (the last one clicked).
    private(set) var primarySelection: UUID?
    /// Selecting one event replaces the selection; nil clears it.
    var selection: UUID? {
        get { primarySelection }
        set { primarySelection = newValue; selectedIDs = newValue.map { [$0] } ?? [] }
    }
    /// Snap moves and the playhead to the source sound's onsets as well as the grid.
    var snapToOnsets = true
    /// Analysis of the document's source sound (waveform lane, onset snapping).
    private(set) var sourceAnalysis: AudioHapticAnalysis?
    private var sourceAnalysisPath: String?
    private var sourceTask: Task<Void, Never>?
    /// Start times when a multi-event move began.
    private var moveOrigins: [UUID: Double] = [:]
    var playhead = 0.0
    /// Points per second on the timeline.
    var zoom = 160.0
    var snapping = true
    var grid = 0.05
    private(set) var fileURL: URL?
    private(set) var dirty = false
    /// What the last open or save could not keep as is (shown in the preview card).
    private(set) var notes: [String] = []
    private(set) var playing = false
    private var liveCommit: Task<Void, Never>?
    private var playTask: Task<Void, Never>?
    /// The document when a drag began; one undo step covers the whole drag.
    private var dragOrigin: ComposerDocument?

    init() { rerender() }

    // MARK: Selection

    /// ⌘- or ⇧-click: add or remove one event.
    func toggleSelection(_ id: UUID) {
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
            if primarySelection == id { primarySelection = selectedIDs.first }
        } else {
            selectedIDs.insert(id)
            primarySelection = id
        }
    }

    func selectAll() {
        selectedIDs = Set(document.tracks.flatMap(\.events).map(\.id))
        if primarySelection == nil || !selectedIDs.contains(primarySelection!) { primarySelection = document.tracks.flatMap(\.events).first?.id }
    }

    func select(layer: String) {
        let ids = document.tracks.flatMap(\.events).filter { $0.layer == layer }.map(\.id)
        selectedIDs = Set(ids)
        primarySelection = ids.first
    }

    func isSelected(_ id: UUID) -> Bool { selectedIDs.contains(id) }

    /// Drops ids that no longer exist (after undo, delete, open).
    private func pruneSelection() {
        let all = Set(document.tracks.flatMap(\.events).map(\.id))
        selectedIDs.formIntersection(all)
        if let p = primarySelection, !all.contains(p) { primarySelection = selectedIDs.first }
    }

    // MARK: Editing

    func edit(_ name: String, undoManager: UndoManager?, _ change: (inout ComposerDocument) -> Void) {
        let before = document
        var after = document
        change(&after)
        guard after != before else { return }
        commit(after, replacing: before, name: name, undoManager: undoManager)
    }

    /// Live changes during a drag; call `endDrag` to record one undo step.
    func drag(_ change: (inout ComposerDocument) -> Void) {
        if dragOrigin == nil { dragOrigin = document }
        change(&document)
    }

    /// Continuous edits (sliders, colour wells): applied live, recorded as
    /// one undo step once they pause for 0.4 s.
    func liveEdit(_ name: String, undoManager: UndoManager?, _ change: (inout ComposerDocument) -> Void) {
        drag(change)
        liveCommit?.cancel()
        liveCommit = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.endDrag(name, undoManager: undoManager)
        }
    }

    func endDrag(_ name: String, undoManager: UndoManager?) {
        liveCommit?.cancel(); liveCommit = nil
        guard let origin = dragOrigin else { return }
        dragOrigin = nil
        let after = document
        document = origin
        guard after != origin else { return }
        commit(after, replacing: origin, name: name, undoManager: undoManager)
    }

    private func commit(_ after: ComposerDocument, replacing before: ComposerDocument, name: String, undoManager: UndoManager?) {
        document = after
        dirty = true
        pruneSelection()
        rerender()
        refreshSourceAnalysis()
        undoManager?.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                model.commit(before, replacing: after, name: name, undoManager: undoManager)
            }
        }
        undoManager?.setActionName(name)
    }

    /// Snaps to a source onset within 8 points, else to the grid.
    func snap(_ t: Double) -> Double {
        let clamped = max(0, min(ComposerDocument.maximumDuration, t))
        guard snapping else { return clamped }
        if snapToOnsets, let onset = nearestOnset(to: clamped, within: 8 / max(1, zoom)) { return onset }
        guard grid > 0 else { return clamped }
        return (clamped / grid).rounded() * grid
    }

    /// Onset times of the source sound on the timeline.
    var sourceOnsets: [Double] {
        guard let a = sourceAnalysis, let source = document.source else { return [] }
        return a.onsets.map { $0.time + source.offset }
    }

    func nearestOnset(to t: Double, within tolerance: Double = .infinity) -> Double? {
        guard let best = sourceOnsets.min(by: { abs($0 - t) < abs($1 - t) }), abs(best - t) <= tolerance else { return nil }
        return best
    }

    // MARK: Moving the selection

    /// Moves every selected event by `delta` seconds (arrow-key nudge), as one undo step.
    func nudge(by delta: Double, undoManager: UndoManager?) {
        guard !selectedIDs.isEmpty else { return }
        let ids = selectedIDs
        edit("Nudge", undoManager: undoManager) { doc in
            let starts = doc.tracks.flatMap(\.events).filter { ids.contains($0.id) }
            guard let earliest = starts.map(\.start).min(), let latest = starts.map(\.end).max() else { return }
            let d = max(-earliest, min(ComposerDocument.maximumDuration - latest, delta))
            for t in doc.tracks.indices { for i in doc.tracks[t].events.indices where ids.contains(doc.tracks[t].events[i].id) {
                doc.tracks[t].events[i].start += d
            } }
            doc.duration = min(ComposerDocument.maximumDuration, max(doc.duration, doc.contentEnd))
        }
    }

    /// The nudge step: the grid when snapping, else 10 ms; `fine` is 1 ms.
    func nudgeStep(fine: Bool) -> Double { fine ? 0.001 : (snapping && grid > 0 ? grid : 0.01) }

    /// Live drag of the selection; `anchor` is the event under the pointer,
    /// whose new start is snapped. Call `endDrag("Move Event", …)` when done.
    func moveSelection(anchor: UUID, translation seconds: Double) {
        if moveOrigins.isEmpty {
            if !selectedIDs.contains(anchor) { selection = anchor }
            for e in document.tracks.flatMap(\.events) where selectedIDs.contains(e.id) { moveOrigins[e.id] = e.start }
        }
        guard let anchorStart = moveOrigins[anchor] else { return }
        let origins = moveOrigins
        let events = document.tracks.flatMap(\.events).filter { origins[$0.id] != nil }
        let earliest = events.compactMap { origins[$0.id] }.min() ?? 0
        let latestEnd = events.map { origins[$0.id]! + $0.duration }.max() ?? 0
        var delta = snap(anchorStart + seconds) - anchorStart
        delta = max(-earliest, min(ComposerDocument.maximumDuration - latestEnd, delta))
        drag { doc in
            for t in doc.tracks.indices { for i in doc.tracks[t].events.indices {
                if let o = origins[doc.tracks[t].events[i].id] { doc.tracks[t].events[i].start = o + delta }
            } }
            doc.duration = min(ComposerDocument.maximumDuration, max(doc.duration, doc.contentEnd))
        }
    }

    func endMove(undoManager: UndoManager?) {
        moveOrigins = [:]
        endDrag(selectedIDs.count > 1 ? "Move Events" : "Move Event", undoManager: undoManager)
    }

    /// Moves each selected event's start to the nearest source onset.
    func alignSelectionToOnsets(undoManager: UndoManager?) {
        let onsets = sourceOnsets
        guard !onsets.isEmpty, !selectedIDs.isEmpty else { return }
        let ids = selectedIDs
        edit("Align to Onsets", undoManager: undoManager) { doc in
            for t in doc.tracks.indices { for i in doc.tracks[t].events.indices where ids.contains(doc.tracks[t].events[i].id) {
                let e = doc.tracks[t].events[i]
                if let best = onsets.min(by: { abs($0 - e.start) < abs($1 - e.start) }) {
                    doc.tracks[t].events[i].start = max(0, min(ComposerDocument.maximumDuration - e.duration, best))
                }
            } }
        }
    }

    func addEvent(on kind: ComposerTrack.Kind, at time: Double, undoManager: UndoManager?) {
        let start = snap(time)
        let content: ComposerEvent.Content = switch kind {
        case .leftActuator, .rightActuator: .parametric(.init(kind: .tone, intensity: 0.5, frequency: 160))
        case .triggers: .trigger(.init(side: .right, design: TriggerDesign.presets[0].design))
        case .lightbar: .lightbar(.init())
        }
        let duration = kind.isActuator ? 0.3 : 0.5
        let event = ComposerEvent(start: start, duration: duration, content: content)
        edit("Add Event", undoManager: undoManager) { doc in
            guard let t = doc.tracks.firstIndex(where: { $0.kind == kind }) else { return }
            doc.tracks[t].events.append(event)
            doc.duration = min(ComposerDocument.maximumDuration, max(doc.duration, event.end))
        }
        selection = event.id
    }

    func addAudioClip(on kind: ComposerTrack.Kind, undoManager: UndoManager?) {
        guard kind.isActuator, let url = AudioFiles.choose() else { return }
        let length = max(0.05, ComposerClips.length(url.path) ?? 1)
        let start = snap(playhead)
        let event = ComposerEvent(start: start, duration: min(length, ComposerDocument.maximumDuration - start),
                                  content: .audioClip(.init(path: url.path)))
        edit("Add Audio Clip", undoManager: undoManager) { doc in
            guard let t = doc.tracks.firstIndex(where: { $0.kind == kind }) else { return }
            doc.tracks[t].events.append(event)
            doc.duration = min(ComposerDocument.maximumDuration, max(doc.duration, event.end))
        }
        selection = event.id
    }

    func addRumble(on kind: ComposerTrack.Kind, undoManager: UndoManager?) {
        guard kind.isActuator else { return }
        let event = ComposerEvent(start: snap(playhead), duration: 0.3, content: .rumble(.init()))
        edit("Add Rumble", undoManager: undoManager) { doc in
            guard let t = doc.tracks.firstIndex(where: { $0.kind == kind }) else { return }
            doc.tracks[t].events.append(event)
            doc.duration = min(ComposerDocument.maximumDuration, max(doc.duration, event.end))
        }
        selection = event.id
    }

    func deleteSelection(undoManager: UndoManager?) {
        let ids = selectedIDs
        guard !ids.isEmpty else { return }
        edit(ids.count > 1 ? "Delete Events" : "Delete Event", undoManager: undoManager) { doc in
            for t in doc.tracks.indices { doc.tracks[t].events.removeAll { ids.contains($0.id) } }
        }
        selection = nil
    }

    /// Copies the selection to just after its last event (keeping relative timing).
    func duplicateSelection(undoManager: UndoManager?) {
        let ids = selectedIDs
        let picked = document.tracks.flatMap(\.events).filter { ids.contains($0.id) }
        guard let first = picked.map(\.start).min(), let last = picked.map(\.end).max() else { return }
        let shift = max(0, min(last - first, ComposerDocument.maximumDuration - last))
        var copies: [UUID] = []
        edit(ids.count > 1 ? "Duplicate Events" : "Duplicate Event", undoManager: undoManager) { doc in
            copies = []
            for t in doc.tracks.indices {
                for e in doc.tracks[t].events where ids.contains(e.id) {
                    var copy = e
                    copy.id = UUID()
                    copy.start = min(ComposerDocument.maximumDuration - copy.duration, e.start + shift)
                    doc.tracks[t].events.append(copy)
                    copies.append(copy.id)
                }
            }
            doc.duration = min(ComposerDocument.maximumDuration, max(doc.duration, doc.contentEnd))
        }
        selectedIDs = Set(copies)
        primarySelection = copies.first
    }

    // MARK: Layers and sounds

    /// Adds every event of `pattern` at `offset` seconds as a layer named
    /// `name`, as one undo step, and selects it.
    func addLayer(_ pattern: HapticPattern, name: String, at offset: Double, clipBase: URL? = nil, undoManager: UndoManager?) {
        var notes: [String] = []
        let incoming = ComposerDocument(pattern: pattern, clipBase: clipBase, notes: &notes)
        let layer = uniqueLayerName(name)
        var added: [UUID] = []
        edit("Add Layer", undoManager: undoManager) { doc in
            added = []
            for track in incoming.tracks {
                guard let t = doc.tracks.firstIndex(where: { $0.kind == track.kind }) else { continue }
                for var e in track.events {
                    e.id = UUID()
                    e.layer = layer
                    e.start = max(0, min(ComposerDocument.maximumDuration - e.duration, e.start + offset))
                    doc.tracks[t].events.append(e)
                    added.append(e.id)
                }
                doc.tracks[t].events.sort { $0.start < $1.start }
            }
            if doc.source == nil, let source = incoming.source {
                doc.source = .init(path: source.path, offset: source.offset + offset)
            }
            doc.duration = min(ComposerDocument.maximumDuration, max(doc.duration, doc.contentEnd))
        }
        selectedIDs = Set(added)
        primarySelection = added.first
        self.notes = notes
    }

    /// Adds a sound's proposal: the sound becomes the source lane (at the
    /// playhead, or 0 in an empty document) and the proposed pattern a layer
    /// aligned with it. One undo step.
    func addProposal(_ pattern: HapticPattern, sound: URL, analysis: AudioHapticAnalysis, undoManager: UndoManager?) {
        let offset = document.contentEnd > 0 ? snap(playhead) : 0
        let before = document
        sourceAnalysis = analysis
        sourceAnalysisPath = sound.path
        var notes: [String] = []
        let incoming = ComposerDocument(pattern: pattern, notes: &notes)
        let layer = uniqueLayerName(sound.deletingPathExtension().lastPathComponent)
        var after = document
        var added: [UUID] = []
        after.source = .init(path: sound.path, offset: offset)
        for track in incoming.tracks {
            guard let t = after.tracks.firstIndex(where: { $0.kind == track.kind }) else { continue }
            for var e in track.events {
                e.id = UUID(); e.layer = layer
                e.start = max(0, min(ComposerDocument.maximumDuration - e.duration, e.start + offset))
                after.tracks[t].events.append(e)
                added.append(e.id)
            }
            after.tracks[t].events.sort { $0.start < $1.start }
        }
        after.duration = min(ComposerDocument.maximumDuration, max(after.duration, after.contentEnd, offset + analysis.duration))
        commit(after, replacing: before, name: "Add Sound Proposal", undoManager: undoManager)
        selectedIDs = Set(added)
        primarySelection = added.first
    }

    func removeSource(undoManager: UndoManager?) {
        edit("Remove Source Sound", undoManager: undoManager) { $0.source = nil }
    }

    func setSourceOffset(_ offset: Double, live: Bool, undoManager: UndoManager?) {
        let apply: (inout ComposerDocument) -> Void = { $0.source?.offset = max(0, min(ComposerDocument.maximumDuration, offset)) }
        if live { liveEdit("Move Source Sound", undoManager: undoManager, apply) } else { edit("Move Source Sound", undoManager: undoManager, apply) }
    }

    private func uniqueLayerName(_ base: String) -> String {
        let existing = Set(document.layers)
        let trimmed = base.isEmpty ? "Layer" : base
        guard existing.contains(trimmed) else { return trimmed }
        var k = 2
        while existing.contains("\(trimmed) \(k)") { k += 1 }
        return "\(trimmed) \(k)"
    }

    /// Re-analyses the source sound when its file changes (off the main actor).
    func refreshSourceAnalysis() {
        guard let path = document.source?.path else {
            sourceTask?.cancel(); sourceAnalysis = nil; sourceAnalysisPath = nil
            return
        }
        guard path != sourceAnalysisPath else { return }
        sourceAnalysisPath = path
        sourceAnalysis = nil
        sourceTask?.cancel()
        sourceTask = Task { [weak self] in
            let analysis = await Task.detached(priority: .userInitiated) {
                try? AudioHapticAnalyzer.analyze(contentsOf: URL(fileURLWithPath: path))
            }.value
            guard !Task.isCancelled, let self, self.document.source?.path == path else { return }
            self.sourceAnalysis = analysis
        }
    }

    /// Replaces the document with a pattern (from the library), like Open.
    func load(_ pattern: HapticPattern, clipBase: URL?, undoManager: UndoManager?) {
        var notes: [String] = []
        let doc = ComposerDocument(pattern: pattern, clipBase: clipBase, notes: &notes)
        stopPlayhead()
        self.notes = notes
        undoManager?.removeAllActions()
        document = doc
        fileURL = nil; dirty = false; selection = nil; playhead = 0
        rerender()
        refreshSourceAnalysis()
    }

    /// Writes the flattened, game-ready pattern (no source sound, no muted lanes).
    @discardableResult
    func exportCombined() throws -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.tactilePattern]
        panel.nameFieldStringValue = "\(Self.fileSafe(document.name)).\(ComposerDocument.fileExtension)"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        try document.combinedPattern.encoded().write(to: url, options: .atomic)
        return url
    }

    var selectedEvent: ComposerEvent? {
        guard let id = selection, let (t, i) = document.event(id) else { return nil }
        return document.tracks[t].events[i]
    }

    func selectedTrackKind() -> ComposerTrack.Kind? {
        guard let id = selection, let (t, _) = document.event(id) else { return nil }
        return document.tracks[t].kind
    }

    func updateSelected(_ name: String, live: Bool = false, undoManager: UndoManager?, _ change: @escaping (inout ComposerEvent) -> Void) {
        guard let id = selection else { return }
        let apply: (inout ComposerDocument) -> Void = { doc in
            guard let (t, i) = doc.event(id) else { return }
            change(&doc.tracks[t].events[i])
            var e = doc.tracks[t].events[i]
            e.start = max(0, min(ComposerDocument.maximumDuration - 0.01, e.start))
            e.duration = max(0.01, min(ComposerDocument.maximumDuration - e.start, e.duration))
            doc.tracks[t].events[i] = e
            doc.duration = min(ComposerDocument.maximumDuration, max(doc.duration, e.end))
        }
        if live { liveEdit(name, undoManager: undoManager, apply) } else { edit(name, undoManager: undoManager, apply) }
    }

    func rerender() {
        mix = ComposerMix.render(document)
    }

    // MARK: Files

    func newDocument(undoManager: UndoManager?) {
        stopPlayhead()
        undoManager?.removeAllActions()
        document = ComposerDocument()
        fileURL = nil; dirty = false; selection = nil; playhead = 0; notes = []
        rerender()
        refreshSourceAnalysis()
    }

    func open(undoManager: UndoManager?) throws {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.tactilePattern, .json]
        panel.allowsMultipleSelection = false
        panel.message = "Open a Tactile pattern (.\(ComposerDocument.fileExtension))."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        var notes: [String] = []
        let doc = try ComposerDocument.load(Data(contentsOf: url), clipBase: url.deletingLastPathComponent(), notes: &notes)
        stopPlayhead()
        self.notes = notes
        undoManager?.removeAllActions()
        document = doc
        fileURL = url; dirty = false; selection = nil; playhead = 0
        rerender()
        refreshSourceAnalysis()
    }

    /// Saves the pattern; returns false when the user cancelled the panel.
    @discardableResult
    func save(as forceAsk: Bool = false) throws -> Bool {
        var url = fileURL
        if url == nil || forceAsk {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.tactilePattern]
            panel.nameFieldStringValue = "\(document.name).\(ComposerDocument.fileExtension)"
            panel.canCreateDirectories = true
            guard panel.runModal() == .OK, let chosen = panel.url else { return false }
            url = chosen
        }
        guard let url else { return false }
        try document.patternData().write(to: url, options: .atomic)
        fileURL = url; dirty = false
        let dropped = document.unsupportedEventCount
        notes = dropped > 0 ? ["\(dropped) event(s) of a kind the pattern format does not hold were not saved."] : []
        return true
    }

    func rename(_ name: String, undoManager: UndoManager?) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        edit("Rename Pattern", undoManager: undoManager) { $0.name = trimmed }
    }

    // MARK: Playback

    /// Length of a play request: the rendered content plus a short tail.
    var playLength: Double { min(ComposerDocument.maximumDuration, max(0.1, max(document.contentEnd, mix.duration) + 0.25)) }

    /// The library pattern the session plays (`LabCommand.pattern`).
    var playbackPattern: HapticPattern { document.pattern }

    /// The path a code snippet loads: the saved file, or a placeholder name.
    var codePath: String { fileURL?.path ?? "\(Self.fileSafe(document.name)).\(HapticPattern.fileExtension)" }

    /// Moves the playhead in real time; the output itself is the session's.
    func startPlayhead(length: Double) {
        playTask?.cancel()
        playing = true
        playhead = 0
        let started = Date()
        playTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let elapsed = Date().timeIntervalSince(started)
                if elapsed >= length { self.playhead = length; break }
                self.playhead = elapsed
                try? await Task.sleep(for: .milliseconds(16))
            }
            self?.playing = false
        }
    }

    func stopPlayhead() {
        playTask?.cancel(); playTask = nil
        playing = false
    }
}

extension ComposerModel {
    nonisolated static func fileSafe(_ name: String) -> String {
        let cleaned = name.components(separatedBy: CharacterSet(charactersIn: "/:\\")).joined(separator: "-")
        return cleaned.isEmpty ? "Pattern" : cleaned
    }
}
