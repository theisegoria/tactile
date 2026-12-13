// A guided comparison of the iPhone against the Mac for three rows of
// Tactile Lab's Bluetooth acceptance table (Rumble, Triggers, Haptics): play
// a clip on the phone, play the same clip through Tactile Lab on the Mac, and
// record whether they feel the same. The result is a note to file beside
// docs/receipts/hardware-acceptance.md. It never marks a row Pass: the phone
// uses Apple's driver, not Tactile's HID path.

public import Foundation
import TactileHaptics
public import CompanionFormat

public struct SideBySideStep: Sendable, Identifiable {
    public enum Row: String, Sendable, Hashable, CaseIterable {
        case rumble = "Rumble", triggers = "Triggers", haptics = "Haptics"
    }

    public var row: Row
    public var clip: LoadedClip
    /// The effect inside a trigger document, for trigger steps.
    public var effectID: String?
    /// What to do on the Mac for this step.
    public var macInstruction: String

    public var id: String { "\(row.rawValue)/\(clip.id)/\(effectID ?? "")" }

    public var title: String {
        if let effectID { return "\(clip.name): \(effectID)" }
        return clip.name
    }
}

public enum SideBySide {
    /// Most steps per row, so a session stays short.
    public static let stepsPerRow = 3

    /// The steps for a set of loaded clips: patterns with rumble events,
    /// official trigger effects, and patterns without rumble.
    public static func steps(from clips: [LoadedClip]) -> [SideBySideStep] {
        var rumble: [SideBySideStep] = [], triggers: [SideBySideStep] = [], haptics: [SideBySideStep] = []
        for clip in clips {
            switch clip.content {
            case let .pattern(pattern, _):
                let hasRumble = pattern.tracks.contains { track in
                    !track.isMuted && track.events.contains { if case .rumble = $0.action { true } else { false } }
                }
                let step = SideBySideStep(row: hasRumble ? .rumble : .haptics, clip: clip, effectID: nil,
                                          macInstruction: "In Tactile Lab, open the Library, pick \(clip.name) and play it.")
                if hasRumble { rumble.append(step) } else { haptics.append(step) }
            case .drive:
                haptics.append(SideBySideStep(row: .haptics, clip: clip, effectID: nil,
                                              macInstruction: "Play the same drive file on the Mac host that owns it."))
            case let .triggers(document):
                for entry in document.effects where entry.spec.isOfficial && entry.spec != .off {
                    triggers.append(SideBySideStep(
                        row: .triggers, clip: clip, effectID: entry.id,
                        macInstruction: "In Tactile Lab, open Triggers, load \(clip.name) and apply \(entry.name)."))
                }
            case .library, .timing:
                break
            }
        }
        return Array(rumble.prefix(stepsPerRow)) + Array(triggers.prefix(stepsPerRow)) + Array(haptics.prefix(stepsPerRow))
    }

    /// The note for the hardware acceptance record, as Markdown.
    public static func note(_ entries: [SideBySideEntry], controllerModel: String, phoneModel: String, date: Date) -> String {
        let day = ISO8601DateFormatter.string(from: date, timeZone: TimeZone(identifier: "UTC") ?? .gmt,
                                              formatOptions: [.withFullDate])
        var lines = [
            "## iPhone side-by-side note, \(day)",
            "",
            "Controller: \(controllerModel.isEmpty ? "not recorded" : controllerModel). Phone: \(phoneModel).",
            "The phone plays through Apple's GameController driver and Core Haptics, not Tactile's HID path, so this note",
            "is a reference for the Rumble, Triggers and Haptics rows. It does not change any row's result.",
            "",
            "| Row | Clip | Mac against iPhone | Notes |",
            "|---|---|---|---|",
        ]
        for entry in entries {
            let notes = entry.notes.replacingOccurrences(of: "|", with: "/").replacingOccurrences(of: "\n", with: " ")
            lines.append("| \(entry.row) | \(entry.clipName) | \(entry.verdict.rawValue) | \(notes) |")
        }
        if entries.isEmpty { lines.append("| | | no clips compared | |") }
        return lines.joined(separator: "\n") + "\n"
    }
}
