import SwiftUI
import Tactile

/// The pattern library: authored patterns and trigger documents by category,
/// with search and an offline preview of each (a render, never playback).
/// Open replaces the Composer's pattern; Add as Layer drops it in at the
/// Composer's playhead.
struct LibraryView: View {
    @Bindable var session: LabSession
    @Environment(\.undoManager) private var undoManager

    private var library: LabLibrary { session.library }

    var body: some View {
        @Bindable var library = session.library
        Group {
            if library.index == nil {
                ContentUnavailableView {
                    Label("No Pattern Library", systemImage: "books.vertical")
                } description: {
                    Text(library.loadError ?? "")
                } actions: {
                    Button("Choose Library Folder…") { library.chooseFolder() }.buttonStyle(.glassProminent)
                }
            } else {
                HStack(spacing: 0) {
                    list.frame(width: 300)
                    Divider()
                    detail.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .searchable(text: $library.query, placement: .toolbar, prompt: Text("Search patterns"))
        .accessibilityIdentifier("libraryView")
    }

    // MARK: List

    private var list: some View {
        @Bindable var library = session.library
        return VStack(spacing: 0) {
            Picker("Category", selection: $library.category) {
                Text("All Categories").tag(String?.none)
                Divider()
                ForEach(library.categories, id: \.self) { c in
                    Label { Text(LabLibrary.title(ofCategory: c)) } icon: { Image(systemName: LabLibrary.symbol(ofCategory: c)) }
                        .tag(Optional(c))
                }
            }
            .labelsHidden()
            .padding(LabSpacing.s)
            .accessibilityLabel("Category")
            List(selection: $library.selectedID) {
                let entries = library.filtered
                ForEach(library.categories.filter { c in entries.contains { $0.category == c } }, id: \.self) { c in
                    Section {
                        ForEach(entries.filter { $0.category == c }) { e in
                            LibraryRow(entry: e).tag(e.id)
                        }
                    } header: {
                        Label { Text(LabLibrary.title(ofCategory: c)) } icon: { Image(systemName: LabLibrary.symbol(ofCategory: c)) }
                    }
                }
            }
            .overlay {
                if library.filtered.isEmpty { ContentUnavailableView.search(text: library.query) }
            }
            Text("\(library.filtered.count) of \(library.index?.entries.count ?? 0)")
                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                .padding(LabSpacing.xs)
        }
    }

    // MARK: Detail

    @ViewBuilder private var detail: some View {
        if let entry = library.selected {
            ScrollView {
                VStack(alignment: .leading, spacing: LabSpacing.m) {
                    LabScreenHeader(title: entry.title, detail: entry.summary)
                    tags(entry)
                    actions(entry)
                    switch entry.kind {
                    case .pattern: PatternPreviewCard(library: library, entry: entry)
                    case .trigger: TriggerDocumentCard(library: library, entry: entry)
                    }
                    Text("Previews are rendered offline. How a pattern feels is unverified until you play it on a controller.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(LabSpacing.l)
                .frame(maxWidth: 1000, alignment: .leading)
            }
        } else {
            ContentUnavailableView("Select a Pattern", systemImage: "books.vertical",
                                   description: Text("Choose a pattern or trigger document to preview it."))
        }
    }

    private func tags(_ entry: HapticLibraryIndex.Entry) -> some View {
        HStack(spacing: LabSpacing.xxs) {
            Label { Text(LabLibrary.title(ofCategory: entry.category)) } icon: { Image(systemName: LabLibrary.symbol(ofCategory: entry.category)) }
                .font(.caption.weight(.medium))
                .padding(.horizontal, LabSpacing.xs).padding(.vertical, 3)
                .background(.tint.opacity(0.15), in: .capsule)
            ForEach(entry.tags, id: \.self) { tag in
                Button(tag) { session.library.query = tag }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .padding(.horizontal, LabSpacing.xs).padding(.vertical, 3)
                    .background(.quaternary, in: .capsule)
                    .help("Search for \u{201C}\(tag)\u{201D}")
            }
        }
    }

    /// Titled buttons where they fit; icon-only Add as Layer and Save a Copy
    /// in a narrow detail column (titles stay as accessibility labels).
    private func actions(_ entry: HapticLibraryIndex.Entry) -> some View {
        ViewThatFits(in: .horizontal) {
            actionsRow(entry, compact: false)
            actionsRow(entry, compact: true)
        }
    }

    private func actionsRow(_ entry: HapticLibraryIndex.Entry, compact: Bool) -> some View {
        GlassEffectContainer(spacing: LabSpacing.xs) {
            HStack(spacing: LabSpacing.xs) {
                if entry.kind == .pattern {
                    Button("Add as Layer", systemImage: "square.3.layers.3d.top.filled") { addLayer(entry) }
                        .labelStyle(CompactableLabelStyle(compact: compact))
                        .buttonStyle(.glass)
                        .help("Add this pattern to the Composer at its playhead, as a layer you can move as one")
                    Button("Open in Composer", systemImage: "timeline.selection") { open(entry) }
                        .buttonStyle(.glassProminent)
                        .keyboardShortcut(.defaultAction)
                        .help("Replace the Composer's pattern with this one")
                        .accessibilityIdentifier("libraryOpen")
                }
                Button("Save a Copy…", systemImage: "square.and.arrow.down") {
                    do { if try library.saveCopy(entry) { session.sounds?.play(.exportComplete) } } catch { session.showError(error) }
                }
                .labelStyle(CompactableLabelStyle(compact: compact))
                .buttonStyle(.glass)
                .help("Save this file to a folder of your choice")
            }
            .fixedSize()
        }
    }

    private func open(_ entry: HapticLibraryIndex.Entry) {
        do {
            let p = try library.pattern(entry)
            session.composer.load(p, clipBase: library.url(of: entry)?.deletingLastPathComponent(), undoManager: undoManager)
            session.tab = .composer
        } catch { session.showError(error) }
    }

    private func addLayer(_ entry: HapticLibraryIndex.Entry) {
        do {
            let p = try library.pattern(entry)
            let composer = session.composer
            composer.addLayer(p, name: entry.title, at: composer.snap(composer.playhead),
                              clipBase: library.url(of: entry)?.deletingLastPathComponent(), undoManager: undoManager)
            session.tab = .composer
        } catch { session.showError(error) }
    }
}

private struct LibraryRow: View {
    let entry: HapticLibraryIndex.Entry
    var body: some View {
        HStack(spacing: LabSpacing.xs) {
            Image(systemName: entry.kind == .pattern ? "waveform.path" : "l2.button.angledtop.vertical.left")
                .foregroundStyle(entry.kind == .pattern ? LabPalette.vibration : LabPalette.resistance)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.title).lineLimit(1)
                Text(entry.tags.prefix(3).joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The rendered left and right actuator signals with the pattern's events marked.
private struct PatternPreviewCard: View {
    let library: LabLibrary
    let entry: HapticLibraryIndex.Entry

    var body: some View {
        let pattern = try? library.pattern(entry)
        let preview = library.preview(entry)
        let duration = max(0.1, pattern?.duration ?? 0, preview?.duration ?? 0)
        LabCard(title: "Preview", symbol: "waveform",
                subtitle: "\(pattern?.tracks.reduce(0) { $0 + $1.events.count } ?? 0) events · \(duration.formatted(.number.precision(.fractionLength(2)))) s") {
            VStack(alignment: .leading, spacing: LabSpacing.xs) {
                ForEach([HapticSide.left, .right], id: \.self) { side in
                    HStack(spacing: LabSpacing.xs) {
                        Text(side == .left ? "L" : "R").font(.caption.weight(.bold)).foregroundStyle(.secondary).frame(width: 14)
                            .accessibilityLabel(side == .left ? "Left actuator" : "Right actuator")
                        ActuatorPreview(preview: preview, side: side, duration: duration,
                                        color: side == .left ? LabPalette.left : LabPalette.right)
                            .frame(height: 56)
                    }
                }
                HStack(spacing: LabSpacing.xs) {
                    Color.clear.frame(width: 14)
                    ProposalLane(pattern: pattern, preview: nil, duration: duration).frame(height: 36)
                }
                if let lights = pattern.map(lightbarKeys), !lights.isEmpty {
                    HStack(spacing: LabSpacing.xs) {
                        Image(systemName: "light.strip.2").foregroundStyle(.secondary).frame(width: 14)
                        GeometryReader { geo in
                            ForEach(Array(lights.enumerated()), id: \.offset) { _, key in
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(Color(red: Double(key.1.red) / 255, green: Double(key.1.green) / 255, blue: Double(key.1.blue) / 255))
                                    .frame(width: 14, height: 14)
                                    .overlay { RoundedRectangle(cornerRadius: 3).strokeBorder(.separator) }
                                    .offset(x: CGFloat(key.0 / duration) * (geo.size.width - 14))
                            }
                        }
                        .frame(height: 14)
                    }
                    .accessibilityLabel("Lightbar colour keys: \(lights.count)")
                }
            }
        }
    }

    private func lightbarKeys(_ p: HapticPattern) -> [(Double, LightbarColor)] {
        p.tracks.filter { !$0.isMuted }.flatMap(\.events).compactMap { e in
            if case let .lightbar(c, _) = e.action { (e.time, c) } else { nil }
        }.sorted { $0.0 < $1.0 }
    }
}

private struct ActuatorPreview: View {
    let preview: HapticPreview?
    let side: HapticSide
    let duration: Double
    let color: Color

    var body: some View {
        Canvas { context, size in
            context.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 6), with: .color(.secondary.opacity(0.08)))
            guard let preview, preview.frameCount > 0 else { return }
            let width = size.width * CGFloat(min(1, preview.duration / duration))
            let columns = max(1, Int(width / 2))
            let peaks = preview.peaks(bucketCount: columns, channel: side)
            let mid = size.height / 2
            var path = Path()
            for (k, p) in peaks.enumerated() {
                let x = CGFloat(k) / CGFloat(columns) * width
                path.move(to: CGPoint(x: x, y: mid - CGFloat(p.max) * mid * 0.9))
                path.addLine(to: CGPoint(x: x, y: mid - CGFloat(p.min) * mid * 0.9 + 0.5))
            }
            context.stroke(path, with: .color(color), lineWidth: 1.2)
        }
        .accessibilityHidden(true)
    }
}

/// Each effect of a trigger document with its resistance and vibration by zone.
private struct TriggerDocumentCard: View {
    let library: LabLibrary
    let entry: HapticLibraryIndex.Entry

    var body: some View {
        let doc = try? library.triggers(entry)
        LabCard(title: "Effects", symbol: "l2.button.angledtop.vertical.left", subtitle: "\(doc?.effects.count ?? 0) effects") {
            VStack(alignment: .leading, spacing: LabSpacing.s) {
                ForEach(doc?.effects ?? []) { effect in
                    HStack(alignment: .center, spacing: LabSpacing.s) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(effect.name).font(.callout.weight(.medium))
                            Text("\(effect.id) · \(TriggerDesign(spec: effect.spec).summary)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            if let notes = effect.notes { Text(notes).font(.caption).foregroundStyle(.secondary) }
                        }
                        .frame(width: 280, alignment: .leading)
                        ZoneBars(curve: effect.curve).frame(height: 36)
                        Text(effect.side.map { $0 == .left ? "L2" : "R2" } ?? "L2/R2").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            .frame(width: 44)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

/// Ten zones of trigger travel: resistance as bars, vibration as a line above.
private struct ZoneBars: View {
    let curve: TriggerCurve
    var body: some View {
        Canvas { context, size in
            let n = curve.zoneResistance.count
            guard n > 0 else { return }
            let w = size.width / CGFloat(n)
            for k in 0..<n {
                let h = CGFloat(curve.zoneResistance[k]) * size.height
                context.fill(Path(roundedRect: CGRect(x: CGFloat(k) * w + 1, y: size.height - h, width: w - 2, height: max(1, h)), cornerRadius: 2),
                             with: .color(LabPalette.resistance.opacity(0.75)))
                let a = CGFloat(curve.zoneAmplitude[k])
                if a > 0 {
                    context.fill(Path(CGRect(x: CGFloat(k) * w + 1, y: 0, width: w - 2, height: 3)), with: .color(LabPalette.vibration.opacity(0.3 + 0.7 * a)))
                }
            }
        }
        .accessibilityHidden(true)
    }
}
