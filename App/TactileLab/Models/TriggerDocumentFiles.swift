import AppKit
import Tactile
import UniformTypeIdentifiers

extension UTType {
    /// `.tactiletrigger` (declared by extension; the app registers no document type).
    static var tactileTrigger: UTType {
        UTType(filenameExtension: TriggerDocument.fileExtension, conformingTo: .json) ?? .json
    }

    /// `.tactiletiming`.
    static var tactileTiming: UTType {
        UTType(filenameExtension: HapticsTimingProfile.fileExtension, conformingTo: .json) ?? .json
    }
}

/// Converts the Trigger Designer's two designs to and from a `TriggerDocument`,
/// the `.tactiletrigger` file a game loads (docs/Formats.md).
enum TriggerDocumentFiles {
    /// Stable ids for the designer's two columns; a game looks effects up by these.
    static let leftID = "l2"
    static let rightID = "r2"

    static func document(name: String, left: TriggerDesign, right: TriggerDesign) -> TriggerDocument {
        TriggerDocument(name: name, effects: [
            TriggerDocumentEntry(id: leftID, name: "L2: \(left.summary)", side: .left, spec: left.spec),
            TriggerDocumentEntry(id: rightID, name: "R2: \(right.summary)", side: .right, spec: right.spec),
        ])
    }

    /// The designs to load: the designer's own ids first, then the first entry
    /// made for each side, then the first two entries in order.
    static func designs(from document: TriggerDocument) -> (left: TriggerDesign?, right: TriggerDesign?) {
        func pick(_ id: String, _ side: TriggerSide, fallbackIndex: Int) -> TriggerDesign? {
            let entry = document.effects.first { $0.id == id }
                ?? document.effects.first { $0.side == side }
                ?? (document.effects.indices.contains(fallbackIndex) ? document.effects[fallbackIndex] : nil)
            return entry.map { TriggerDesign(spec: $0.spec) }
        }
        return (pick(leftID, .left, fallbackIndex: 0), pick(rightID, .right, fallbackIndex: 1))
    }

    /// Asks where to save and writes the document. Returns the URL, or nil when cancelled.
    @MainActor static func export(_ document: TriggerDocument) throws -> URL? {
        let problems = document.validate()
        if let first = problems.first { throw LabError.invalid("The trigger document is not valid: \(first)") }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.tactileTrigger]
        panel.nameFieldStringValue = "\(document.name).\(TriggerDocument.fileExtension)".replacingOccurrences(of: "/", with: "-")
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        try document.write(to: url)
        return url
    }

    /// Asks for a `.tactiletrigger` file and reads it. Nil when cancelled.
    @MainActor static func chooseAndRead() throws -> TriggerDocument? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.tactileTrigger, .json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return try TriggerDocument(contentsOf: url)
    }
}
