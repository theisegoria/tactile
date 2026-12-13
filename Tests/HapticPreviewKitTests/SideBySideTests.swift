// P2-1: the guided iPhone-against-Mac session and its note.

import Foundation
import Testing
import CompanionFormat
@testable import HapticPreviewKit

@Suite struct SideBySideTests {
    @Test func theSessionWalksRumbleTriggersAndHaptics() throws {
        let clips = try ClipLoader.loadLibrary(at: librarySamples).clips
            + [try ClipLoader.load(formatSamples.appendingPathComponent("example.tactiletrigger"))]
        let steps = SideBySide.steps(from: clips)
        #expect(steps.map(\.row).reduce(into: [SideBySideStep.Row]()) { if $0.last != $1 { $0.append($1) } } == [.rumble, .triggers, .haptics])
        for row in SideBySideStep.Row.allCases {
            let count = steps.filter { $0.row == row }.count
            #expect(count > 0 && count <= SideBySide.stepsPerRow)
        }
        // Only effects GameController can play are offered for the trigger row.
        for step in steps where step.row == .triggers {
            guard case let .triggers(document) = step.clip.content else {
                Issue.record("not a trigger document")
                continue
            }
            let entry = try document.entry(id: step.effectID)
            #expect(entry.spec.isOfficial && TriggerMapper.map(entry.spec, gain: 1).command != nil)
            #expect(step.macInstruction.contains("Tactile Lab"))
        }
        #expect(Set(steps.map(\.id)).count == steps.count)
    }

    @Test func theNoteIsANoteAndNeverAPass() {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let entries = [
            SideBySideEntry(row: "Rumble", clipName: "explosion-near", clipSHA256: "ab", verdict: .same, notes: "", recordedAt: date),
            SideBySideEntry(row: "Triggers", clipName: "weapon-triggers: pistol", clipSHA256: "cd", verdict: .onlyOneWorks,
                            notes: "Mac | silent\non R2", recordedAt: date),
        ]
        let note = SideBySide.note(entries, controllerModel: "DualSense Edge", phoneModel: "iPhone17,1", date: date)
        #expect(note.hasPrefix("## iPhone side-by-side note, 2027-01-15\n"))
        #expect(note.contains("Controller: DualSense Edge. Phone: iPhone17,1."))
        #expect(note.contains("| Rumble | explosion-near | same |  |"))
        #expect(note.contains("| Triggers | weapon-triggers: pistol | only one works | Mac / silent on R2 |"))
        #expect(note.contains("It does not change any row's result."))
        #expect(!note.contains("Pass"))
        #expect(SideBySide.note([], controllerModel: "", phoneModel: "iPhone17,1", date: date).contains("no clips compared"))
    }
}
