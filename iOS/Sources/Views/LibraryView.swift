import SwiftUI
import UniformTypeIdentifiers
import HapticPreviewKit

/// Tactile's library by folder, imported files and clips sent from the Mac.
struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @State private var isImporting = false
    @State private var search = ""

    var body: some View {
        List {
            if let index = model.libraryIndex {
                ForEach(index.categories, id: \.self) { category in
                    let clips = model.libraryClips.filter { clip in
                        guard let entry = model.libraryEntry(for: clip) else { return false }
                        return entry.category == category && entry.matches(search)
                    }
                    if !clips.isEmpty {
                        Section(category.capitalized) { ForEach(clips) { ClipRow(clip: $0, title: model.libraryEntry(for: $0)?.title) } }
                    }
                }
            }
            if !model.importedClips.isEmpty {
                Section("Imported") { ForEach(model.importedClips) { ClipRow(clip: $0, title: nil) } }
            }
            if !model.macClips.isEmpty {
                Section("From Mac") { ForEach(model.macClips) { ClipRow(clip: $0, title: nil) } }
            }
            if !model.loadErrors.isEmpty {
                Section("Could not open") {
                    ForEach(model.loadErrors, id: \.description) { error in
                        VStack(alignment: .leading) {
                            Text(error.file)
                            Text(error.message).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .searchable(text: $search)
        .navigationTitle("Library")
        .toolbar {
            Button("Import", systemImage: "square.and.arrow.down") { isImporting = true }.accessibilityIdentifier("importClips")
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.json, .data, .wav, .zip, .folder],
                      allowsMultipleSelection: true) { result in
            if case let .success(urls) = result { model.importItems(urls) }
        }
    }
}

private struct ClipRow: View {
    @Environment(AppModel.self) private var model
    let clip: LoadedClip
    let title: String?

    var body: some View {
        NavigationLink {
            ClipView(clip: clip, title: title ?? clip.name)
        } label: {
            HStack {
                VStack(alignment: .leading) {
                    Text(title ?? clip.name)
                    Text(subtitle).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
                if clip.playbackModes.contains(.native) {
                    Button("Native") { model.play(clip, mode: .native) }
                        .accessibilityIdentifier("playNative-\(clip.name)")
                }
                if clip.playbackModes.contains(.rendered) {
                    Button("Rendered") { model.play(clip, mode: .rendered) }
                        .accessibilityIdentifier("playRendered-\(clip.name)")
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    private var subtitle: String {
        guard let rating = model.review.lastRating(clipSHA256: clip.sha256) else { return clip.kindLabel }
        return "\(clip.kindLabel) · last rated \(rating.felt ? "felt" : "not felt"), strength \(rating.strength), match \(rating.match)"
    }
}
