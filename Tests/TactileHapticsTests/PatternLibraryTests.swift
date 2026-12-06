// The shipped content library (Samples/Library): every file matches the
// authored definitions byte for byte (regenerate with
// TACTILE_REGENERATE_SAMPLES=1 and review the diff), decodes, validates and
// renders. Nothing is played.

import Foundation
import Testing
import TactileCore
@testable import TactileHaptics

private let libraryDir = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Samples/Library")

private var regenerating: Bool { ProcessInfo.processInfo.environment["TACTILE_REGENERATE_SAMPLES"] == "1" }

private func golden(_ relative: String, _ data: Data) throws {
    let url = libraryDir.appendingPathComponent(relative)
    if regenerating {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }
    #expect(try Data(contentsOf: url) == data, "\(relative) differs from PatternLibraryContent; regenerate deliberately")
}

@Suite(.serialized) struct PatternLibraryTests {
    @Test func filesMatchTheAuthoredContent() throws {
        for item in PatternLibraryContent.items {
            if let p = item.pattern { try golden(item.entry.file, p.encoded()) }
            if let d = item.triggers { try golden(item.entry.file, d.encoded()) }
        }
        try golden(HapticLibraryIndex.fileName, PatternLibraryContent.index.encoded())
    }

    @Test func libraryIsComplete() throws {
        let index = try HapticLibraryIndex(directory: libraryDir)
        #expect(index.problems(in: libraryDir).isEmpty, "\(index.problems(in: libraryDir))")
        #expect(index.entries.count >= 30)
        #expect(index.entries.filter { $0.kind == .pattern }.count >= 30)
        #expect(index.categories == ["weapons", "footsteps", "vehicles", "impacts", "ui", "environment"])
        // The brief's required content is present.
        for id in ["pistol", "rifle-burst", "shotgun", "bow", "reload", "dry-fire", "concrete", "metal-grate", "gravel",
                   "engine-idle", "engine-rev", "punch", "ui-select", "ui-confirm", "ui-error", "rain", "heartbeat",
                   "explosion-near", "explosion-far", "weapon-triggers"] {
            #expect(index.entries.contains { $0.id == id }, "missing \(id)")
        }
        // No stray files beside the indexed ones.
        let listed = Set(index.entries.map(\.file) + [HapticLibraryIndex.fileName])
        let found = FileManager.default.enumerator(at: libraryDir, includingPropertiesForKeys: nil)!
            .compactMap { ($0 as? URL) }.filter { !$0.hasDirectoryPath }
            .map { String($0.standardizedFileURL.path.dropFirst(libraryDir.standardizedFileURL.path.count + 1)) }
        #expect(Set(found) == listed)
    }

    @Test func everyPatternRendersAndStaysInRange() throws {
        let index = try HapticLibraryIndex(directory: libraryDir)
        for e in index.entries where e.kind == .pattern {
            let p = try HapticPattern(contentsOf: index.url(of: e, in: libraryDir))
            #expect(p.duration > 0 && p.duration <= 3, "\(e.id) lasts \(p.duration) s")
            let r = try HapticPatternRenderer.renderOffline(p)
            #expect(r.left.contains { $0 != 0 } || r.right.contains { $0 != 0 }, "\(e.id) renders silent")
            // Every trigger change builds, and every trigger left on is switched off again.
            var on: [TriggerSide: Bool] = [:]
            for c in p.controlTimeline() { if case let .trigger(side, effect) = c.change { on[side] = effect != .off } }
            #expect(!on.values.contains(true), "\(e.id) leaves a trigger effect on")
            let triggerEvents = p.tracks.flatMap(\.events).filter { if case .trigger = $0.action { true } else { false } }
            #expect(p.controlTimeline().filter { if case .trigger = $0.change { true } else { false } }.count == triggerEvents.count)
        }
    }

    @Test func searchMatchesEveryWord() throws {
        let index = PatternLibraryContent.index
        #expect(index.entries.filter { $0.matches("gun automatic") }.map(\.id).sorted() == ["pistol", "rifle-burst", "smg"])  // "semi-automatic" counts
        #expect(index.entries.filter { $0.matches("EXPLOSION") }.count == 2)
        #expect(index.entries.allSatisfy { $0.matches("  ") })
        #expect(index.entries.filter { $0.matches("zzz") }.isEmpty)
    }

    @Test func indexFormatChecks() throws {
        let data = try PatternLibraryContent.index.encoded()
        #expect(try HapticLibraryIndex(data: data) == PatternLibraryContent.index)
        let newer = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\"schemaVersion\" : 1", with: "\"schemaVersion\" : 2")
        #expect(throws: HapticLibraryIndex.Failure.unsupportedSchemaVersion(2)) { try HapticLibraryIndex(data: Data(newer.utf8)) }
        let other = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "tactile.library", with: "tactile.trigger")
        #expect(throws: HapticLibraryIndex.Failure.wrongFormat("tactile.trigger")) { try HapticLibraryIndex(data: Data(other.utf8)) }
    }
}
