import AppKit
import Foundation
import Observation
import Tactile

/// The pattern library the Library section browses: the app's bundled copy
/// of the repository's `Samples/Library` (an `index.json` beside its files),
/// or a folder the user picks. Previews are offline renders, cached per entry.
@MainActor @Observable
final class LabLibrary {
    private(set) var index: HapticLibraryIndex?
    private(set) var directory: URL?
    private(set) var loadError: String?
    var query = ""
    /// nil shows every category.
    var category: String?
    var selectedID: String?
    @ObservationIgnored private var previews: [String: HapticPreview] = [:]

    init(directory: URL? = LabLibrary.bundledDirectory) {
        if let directory { load(from: directory) } else { loadError = String(localized: "The bundled pattern library is missing.") }
    }

    /// `Library` in the app bundle (copied from Samples/Library at build time).
    static var bundledDirectory: URL? {
        Bundle.main.url(forResource: "Library", withExtension: nil)
    }

    func load(from directory: URL) {
        do {
            index = try HapticLibraryIndex(directory: directory)
            self.directory = directory
            loadError = nil
            previews = [:]
            if selectedID == nil || entry(selectedID!) == nil { selectedID = index?.entries.first?.id }
        } catch {
            loadError = String(localized: "No pattern library in \(directory.lastPathComponent): \(error.localizedDescription)")
        }
    }

    /// Asks for a folder that holds an `index.json`.
    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.message = String(localized: "Choose a folder with a pattern library index (index.json).")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        load(from: url)
    }

    var categories: [String] { index?.categories ?? [] }

    /// Entries matching the category and every word of the search.
    var filtered: [HapticLibraryIndex.Entry] {
        (index?.entries ?? []).filter { (category == nil || $0.category == category) && $0.matches(query) }
    }

    func entry(_ id: String) -> HapticLibraryIndex.Entry? { index?.entries.first { $0.id == id } }

    var selected: HapticLibraryIndex.Entry? { selectedID.flatMap(entry) }

    func url(of entry: HapticLibraryIndex.Entry) -> URL? { directory.map { $0.appendingPathComponent(entry.file) } }

    func pattern(_ entry: HapticLibraryIndex.Entry) throws -> HapticPattern {
        guard entry.kind == .pattern, let url = url(of: entry) else { throw CocoaError(.fileReadUnsupportedScheme) }
        return try HapticPattern(contentsOf: url)
    }

    func triggers(_ entry: HapticLibraryIndex.Entry) throws -> TriggerDocument {
        guard entry.kind == .trigger, let url = url(of: entry) else { throw CocoaError(.fileReadUnsupportedScheme) }
        return try TriggerDocument(contentsOf: url)
    }

    /// The offline render of a pattern entry (no device; nil for triggers or unreadable files).
    func preview(_ entry: HapticLibraryIndex.Entry) -> HapticPreview? {
        if let hit = previews[entry.id] { return hit }
        guard let p = try? pattern(entry) else { return nil }
        let base = url(of: entry)?.deletingLastPathComponent()
        let r = try? HapticPatternRenderer.renderOffline(p, clipLoader: HapticPatternRenderer.fileClipLoader(relativeTo: base))
        previews[entry.id] = r
        return r
    }

    /// Writes a copy of an entry's file where the user chooses.
    func saveCopy(_ entry: HapticLibraryIndex.Entry) throws -> Bool {
        guard let source = url(of: entry) else { return false }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [entry.kind == .pattern ? .tactilePattern : .tactileTrigger]
        panel.nameFieldStringValue = source.lastPathComponent
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let target = panel.url else { return false }
        try Data(contentsOf: source).write(to: target, options: .atomic)
        return true
    }

    /// The localised name of a shipped category (others show as written).
    static func title(ofCategory category: String) -> LocalizedStringResource {
        switch category {
        case "weapons": "Weapons"
        case "footsteps": "Footsteps"
        case "vehicles": "Vehicles"
        case "impacts": "Impacts"
        case "ui": "Interface"
        case "environment": "Environment"
        default: LocalizedStringResource(stringLiteral: category.capitalized)
        }
    }

    static func symbol(ofCategory category: String) -> String {
        switch category {
        case "weapons": "scope"
        case "footsteps": "shoeprints.fill"
        case "vehicles": "car"
        case "impacts": "burst"
        case "ui": "cursorarrow.click"
        case "environment": "cloud.rain"
        default: "square.grid.2x2"
        }
    }
}
