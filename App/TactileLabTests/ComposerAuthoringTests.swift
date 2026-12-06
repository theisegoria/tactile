import AVFAudio
import Foundation
import Testing
import Tactile
@testable import Tactile_Lab

/// Composer authoring upgrades: layers, multi-select, nudge and undo, onset
/// snapping, the source-sound lane in files, the combined export, and the
/// bundled pattern library. Offline; nothing plays.
@MainActor
@Suite struct ComposerAuthoringTests {
    private func emptyModel() -> (ComposerModel, UndoManager) {
        let model = ComposerModel()
        let undo = UndoManager()
        undo.groupsByEvent = false
        model.newDocument(undoManager: undo)
        return (model, undo)
    }

    private func step(_ undo: UndoManager, _ body: () -> Void) {
        undo.beginUndoGrouping(); body(); undo.endUndoGrouping()
    }

    private var pistol: HapticPattern {
        HapticPattern(name: "Pistol", tracks: [HapticPatternTrack(id: "fx", name: "Effects", events: [
            HapticPatternEvent(id: "a", time: 0, .effect(.click(intensity: 1, frequency: 250), side: .right)),
            HapticPatternEvent(id: "b", time: 0.1, .effect(.impact(intensity: 0.8), side: .left)),
        ])])
    }

    @Test func layersArriveTogetherSelectedAndUndoAsOne() {
        let (model, undo) = emptyModel()
        step(undo) { model.addLayer(pistol, name: "Pistol", at: 1, undoManager: undo) }
        let events = model.document.tracks.flatMap(\.events)
        #expect(events.count == 2)
        #expect(events.allSatisfy { $0.layer == "Pistol" })
        #expect(Set(events.map(\.start)) == [1, 1.1])
        #expect(model.selectedIDs == Set(events.map(\.id)))
        step(undo) { model.addLayer(pistol, name: "Pistol", at: 2, undoManager: undo) }
        #expect(model.document.layers == ["Pistol", "Pistol 2"])
        undo.undo()
        #expect(model.document.layers == ["Pistol"])
        undo.undo()
        #expect(model.document.tracks.flatMap(\.events).isEmpty)
        undo.redo()
        #expect(model.document.tracks.flatMap(\.events).count == 2)
    }

    @Test func nudgeMovesTheWholeSelectionAndClampsAtZero() {
        let (model, undo) = emptyModel()
        model.snapping = true; model.grid = 0.05
        step(undo) { model.addLayer(pistol, name: "P", at: 0.1, undoManager: undo) }
        step(undo) { model.nudge(by: model.nudgeStep(fine: false), undoManager: undo) }
        #expect(Set(model.document.tracks.flatMap(\.events).map { ($0.start * 1000).rounded() }) == [150, 250])
        step(undo) { model.nudge(by: -1, undoManager: undo) }  // clamps: the earliest event stops at 0
        #expect(Set(model.document.tracks.flatMap(\.events).map { ($0.start * 1000).rounded() }) == [0, 100])
        undo.undo(); undo.undo()
        #expect(Set(model.document.tracks.flatMap(\.events).map { ($0.start * 1000).rounded() }) == [100, 200])
        #expect(model.nudgeStep(fine: true) == 0.001)
    }

    @Test func toggleSelectionDeleteAndDuplicate() {
        let (model, undo) = emptyModel()
        step(undo) { model.addLayer(pistol, name: "P", at: 0, undoManager: undo) }
        let ids = model.document.tracks.flatMap(\.events).map(\.id)
        model.selection = ids[0]
        model.toggleSelection(ids[1])
        #expect(model.selectedIDs.count == 2 && model.primarySelection == ids[1])
        model.toggleSelection(ids[1])
        #expect(model.selectedIDs == [ids[0]] && model.primarySelection == ids[0])
        model.selectAll()
        step(undo) { model.duplicateSelection(undoManager: undo) }
        #expect(model.document.tracks.flatMap(\.events).count == 4)
        #expect(model.selectedIDs.count == 2 && model.selectedIDs.isDisjoint(with: ids))
        step(undo) { model.deleteSelection(undoManager: undo) }
        #expect(model.document.tracks.flatMap(\.events).count == 2)
        undo.undo()
        #expect(model.document.tracks.flatMap(\.events).count == 4)
    }

    @Test func dragMovesTheSelectionAsOneUndoStep() {
        let (model, undo) = emptyModel()
        model.snapping = false
        step(undo) { model.addLayer(pistol, name: "P", at: 1, undoManager: undo) }
        let anchor = model.primarySelection!
        model.moveSelection(anchor: anchor, translation: 0.25)
        model.moveSelection(anchor: anchor, translation: 0.5)
        step(undo) { model.endMove(undoManager: undo) }
        #expect(Set(model.document.tracks.flatMap(\.events).map { ($0.start * 1000).rounded() }) == [1500, 1600])
        undo.undo()
        #expect(Set(model.document.tracks.flatMap(\.events).map { ($0.start * 1000).rounded() }) == [1000, 1100])
    }

    @Test func proposalSetsTheSourceSnapsToOnsetsAndRoundTrips() throws {
        let (model, undo) = emptyModel()
        let url = try writeImpulses([0.2, 0.6], length: 1)
        defer { try? FileManager.default.removeItem(at: url) }
        let analysis = try AudioHapticAnalyzer.analyze(contentsOf: url)
        step(undo) { model.addProposal(analysis.proposedPattern(name: "Shots"), sound: url, analysis: analysis, undoManager: undo) }
        #expect(model.document.source?.path == url.path)
        #expect(model.document.layers == [url.deletingPathExtension().lastPathComponent])
        #expect(model.sourceOnsets.count == 2)
        // Snapping prefers an onset within 8 points of the pointer.
        model.zoom = 160; model.snapping = true; model.grid = 0.25
        let onset = model.sourceOnsets[0]
        #expect(model.snap(onset + 0.03) == onset)
        #expect(model.snap(onset + 0.2) == 0.5)
        // Align moves a stray event onto the nearest onset.
        model.selection = model.document.tracks.flatMap(\.events).first!.id
        step(undo) { model.nudge(by: 0.04, undoManager: undo) }
        step(undo) { model.alignSelectionToOnsets(undoManager: undo) }
        #expect(model.selectedEvent.map { abs($0.start - onset) < 1e-9 } == true)

        // Saved: the source is a muted track, the content is unchanged on reload.
        let saved = model.document.pattern
        let source = try #require(saved.tracks.first { $0.id == ComposerDocument.sourceTrackID })
        #expect(source.isMuted && source.events.count == 1)
        var notes: [String] = []
        let back = try ComposerDocument.load(saved.encoded(), clipBase: nil, notes: &notes)
        #expect(back.source == model.document.source)
        #expect(back.pattern == saved)
        // The combined export drops the source and muted lanes, and renders the same.
        let combined = model.document.combinedPattern
        #expect(!combined.tracks.contains { $0.id == ComposerDocument.sourceTrackID || $0.isMuted })
        #expect(try HapticPatternRenderer.renderOffline(combined) == HapticPatternRenderer.renderOffline(saved))
        // Removing the source keeps the haptics.
        step(undo) { model.removeSource(undoManager: undo) }
        #expect(model.document.source == nil && !model.document.tracks.flatMap(\.events).isEmpty)
    }

    @Test func bundledLibraryLoadsAndOpensInTheComposer() throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Samples/Library")
        let library = LabLibrary(directory: LabLibrary.bundledDirectory ?? dir)
        #expect(library.loadError == nil)
        let entries = try #require(library.index?.entries)
        #expect(entries.count >= 30)
        library.query = "shotgun"
        #expect(library.filtered.map(\.id) == ["shotgun"])
        library.query = ""; library.category = "ui"
        #expect(library.filtered.count == 5)
        let pistolEntry = try #require(library.entry("pistol"))
        #expect(library.preview(pistolEntry)?.frameCount ?? 0 > 0)
        let triggers = try library.triggers(try #require(library.entry("weapon-triggers")))
        #expect(triggers.effects.count >= 6)

        let (model, undo) = emptyModel()
        model.load(try library.pattern(pistolEntry), clipBase: nil, undoManager: undo)
        #expect(model.document.name == "Pistol shot")
        #expect(!model.document.tracks.flatMap(\.events).isEmpty)
        #expect(!model.mix.isSilent)
    }

    @Test func soundProposalModelAnalysesOffline() async throws {
        let url = try writeImpulses([0.1, 0.3, 0.5, 0.7], length: 0.9)
        defer { try? FileManager.default.removeItem(at: url) }
        let p = SoundProposalModel(url: url)
        var announced = 0
        p.onFirstAnalysis = { announced += 1 }
        p.start()
        for _ in 0..<300 where p.phase != .ready { try await Task.sleep(for: .milliseconds(10)) }
        #expect(p.phase == .ready)
        #expect(p.analysis?.onsets.count == 4)
        #expect(p.trigger != nil)
        #expect(p.patternWithSource?.tracks.last?.id == ComposerDocument.sourceTrackID)
        p.settings.bodyStyle = .none
        for _ in 0..<300 where p.pattern?.tracks.contains(where: { $0.id == "body" }) != false { try await Task.sleep(for: .milliseconds(10)) }
        #expect(p.pattern?.tracks.contains { $0.id == "body" } == false)
        #expect(announced == 1)
    }

    private func writeImpulses(_ times: [Double], length: Double) throws -> URL {
        let rate = 48_000.0
        var x = [Float](repeating: 0, count: Int(length * rate))
        for t in times { x[Int(t * rate)] = 1 }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("composer-\(UUID().uuidString).caf")
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(x.count))!
        buffer.frameLength = AVAudioFrameCount(x.count)
        for i in x.indices { buffer.floatChannelData![0][i] = x[i] }
        try file.write(from: buffer)
        return url
    }
}
