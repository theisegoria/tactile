import AppKit
import SwiftUI
import Tactile

/// Haptic Composer: a timeline of actuator, trigger and lightbar events with
/// an offline waveform preview, undo, `.tactilepattern` files (the library's
/// `HapticPattern`) and Copy as Code in five languages.
///
/// The waveform is `HapticPatternRenderer.renderOffline` of the converted
/// pattern. Play sends the pattern through the session (`LabCommand.pattern`,
/// played by the library's pattern player: actuator audio streamed, trigger
/// and lightbar changes on schedule), so simulation sends nothing and Stop
/// All ends it. "Apply at Playhead" sends the trigger and lightbar state at
/// the playhead.
struct ComposerView: View {
    @Bindable var session: LabSession
    @State private var model: ComposerModel
    @State private var proposal: SoundProposalModel?
    @State private var dropTargeted = false
    @State private var showCode = false
    @State private var renaming = false
    @State private var newName = ""
    @Environment(\.undoManager) private var undoManager

    init(session: LabSession) {
        self.session = session
        _model = State(initialValue: session.composer)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                LabScreenHeader(title: "Haptic Composer",
                                detail: "Lay out actuator haptics, audio clips, rumble, trigger effects and lightbar colours on a timeline. The waveform is rendered offline, with no controller needed.") {
                    fileActions
                }
                NoControllerNotice(session: session)
                transport
                LabCard(title: model.document.name + (model.dirty ? " — Edited" : ""), symbol: "timeline.selection",
                        subtitle: "\(model.document.tracks.flatMap(\.events).count) events · \(model.document.contentEnd.formatted(.number.precision(.fractionLength(2)))) s of content") {
                    addMenu
                } content: {
                    VStack(alignment: .leading, spacing: LabSpacing.s) {
                        if model.document.source == nil { soundDropHint }
                        ComposerTimeline(model: model)
                        if !model.document.layers.isEmpty || model.selectedIDs.count > 1 { layerBar }
                    }
                }
                HStack(alignment: .top, spacing: 16) {
                    LabCard(title: "Event", symbol: "slider.horizontal.3") {
                        ComposerInspector(model: model)
                    }
                    .frame(minWidth: 300, maxWidth: .infinity)
                    preview.frame(minWidth: 220, maxWidth: 300)
                }
            }
            .padding(24)
            .frame(maxWidth: 1200)
            .frame(maxWidth: .infinity)
        }
        .sheet(isPresented: $showCode) {
            CodeExportSheet(title: "Copy as Code — \(model.document.name)",
                            code: { TactileCodeExport.pattern(path: model.codePath, language: $0) },
                            note: model.fileURL == nil ? "The snippet loads the pattern file; save the pattern first and the path fills in." : "Loads \(model.codePath).")
        }
        .alert("Rename Pattern", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Rename") { model.rename(newName, undoManager: undoManager) }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(item: $proposal) { p in
            SoundToHapticsSheet(proposal: p, add: { p in
                guard let pattern = p.pattern, let analysis = p.analysis else { return }
                model.addProposal(pattern, sound: p.url, analysis: analysis, undoManager: undoManager)
            }, saved: { session.sounds?.play(.patternSaved) }, failed: { session.showError($0) })
        }
        .dropDestination(for: URL.self) { urls, _ in
            handleDrop(urls)
        } isTargeted: { dropTargeted = $0 }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 16).strokeBorder(LabPalette.accent, style: StrokeStyle(lineWidth: 3, dash: [8, 6]))
                    .padding(LabSpacing.xs).allowsHitTesting(false)
            }
        }
        .onChange(of: session.activeOperation) { _, operation in
            if operation == nil, model.playing { model.stopPlayhead() }
        }
        .onDisappear { model.stopPlayhead() }
        .accessibilityIdentifier("composerView")
    }

    // MARK: Header actions

    /// Titled buttons where they fit; icon-only Sound to Haptics and Copy as
    /// Code at the minimum window width (titles stay as accessibility labels).
    private var fileActions: some View {
        ViewThatFits(in: .horizontal) {
            fileActionsRow(compact: false)
            fileActionsRow(compact: true)
        }
    }

    private func fileActionsRow(compact: Bool) -> some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                Menu {
                    Button("New Pattern") { model.newDocument(undoManager: undoManager) }
                    Button("Open…") { run { try model.open(undoManager: undoManager) } }
                    Divider()
                    Button("Save") { run { if try model.save() { session.sounds?.play(.patternSaved) } } }
                        .keyboardShortcut("s", modifiers: .command)
                    Button("Save As…") { run { if try model.save(as: true) { session.sounds?.play(.patternSaved) } } }
                        .keyboardShortcut("s", modifiers: [.command, .shift])
                    Button("Export Combined Pattern…") {
                        run { if try model.exportCombined() != nil { session.sounds?.play(.exportComplete) } }
                    }
                    .keyboardShortcut("e", modifiers: [.command, .option])
                    .help("Write every unmuted lane flattened into one game-ready .tactilepattern, without the source sound")
                    Divider()
                    Button("Import Sound…") { importSound() }
                        .keyboardShortcut("i", modifiers: [.command, .shift])
                    Button("Add Pattern as Layer…") { run { try addPatternLayerFromFile() } }
                    Divider()
                    Button("Rename…") { newName = model.document.name; renaming = true }
                } label: {
                    Label("File", systemImage: "doc").labelStyle(.titleAndIcon)
                }
                .menuStyle(.button).buttonStyle(.glass).fixedSize()
                Button("Sound to Haptics…", systemImage: "waveform.badge.plus") { importSound() }
                    .buttonStyle(.glass)
                    .help("Turn a sound effect into an editable haptic pattern (⇧⌘I, or drop a sound file here)")
                    .accessibilityIdentifier("composerImportSound")
                Button("Copy as Code", systemImage: "chevron.left.forwardslash.chevron.right") { showCode = true }
                    .buttonStyle(.glass)
                    .help("Copy code that loads this pattern, for Swift, C or a game engine")
                    .accessibilityIdentifier("composerCopyCode")
            }
            .labelStyle(CompactableLabelStyle(compact: compact))
            .fixedSize()
        }
    }

    private var addMenu: some View {
        HStack(spacing: LabSpacing.xs) {
            selectionMenu
            addEventMenu
        }
    }

    private var selectionMenu: some View {
        Menu {
            Button("Select All") { model.selectAll() }.keyboardShortcut("a", modifiers: .command)
            Button("Deselect All") { model.selection = nil }.keyboardShortcut("a", modifiers: [.command, .shift])
            if !model.document.layers.isEmpty {
                Menu("Select Layer") {
                    ForEach(model.document.layers, id: \.self) { layer in Button(layer) { model.select(layer: layer) } }
                }
            }
            Divider()
            Button("Nudge Earlier") { model.nudge(by: -model.nudgeStep(fine: false), undoManager: undoManager) }
                .keyboardShortcut("[", modifiers: .command)
            Button("Nudge Later") { model.nudge(by: model.nudgeStep(fine: false), undoManager: undoManager) }
                .keyboardShortcut("]", modifiers: .command)
            Button("Align to Nearest Onset") { model.alignSelectionToOnsets(undoManager: undoManager) }
                .keyboardShortcut("k", modifiers: .command)
                .disabled(model.sourceOnsets.isEmpty)
            Divider()
            Button("Duplicate") { model.duplicateSelection(undoManager: undoManager) }.keyboardShortcut("d", modifiers: .command)
            Button("Delete", role: .destructive) { model.deleteSelection(undoManager: undoManager) }
        } label: {
            Label(model.selectedIDs.count > 1 ? "\(model.selectedIDs.count) Selected" : "Selection", systemImage: "cursorarrow.rays")
        }
        .menuStyle(.button).buttonStyle(.glass).fixedSize()
        .accessibilityIdentifier("composerSelection")
    }

    private var addEventMenu: some View {
        Menu {
            ForEach(ComposerTrack.Kind.allCases, id: \.self) { kind in
                Button("\(kind.isActuator ? "Haptic effect" : kind == .triggers ? "Trigger effect" : "Colour key") on \(kind.title)") {
                    model.addEvent(on: kind, at: model.playhead, undoManager: undoManager)
                }
            }
            Divider()
            Button("Audio Clip on Left Actuator…") { model.addAudioClip(on: .leftActuator, undoManager: undoManager) }
            Button("Audio Clip on Right Actuator…") { model.addAudioClip(on: .rightActuator, undoManager: undoManager) }
            Divider()
            Button("Rumble on Left (heavy) Motor") { model.addRumble(on: .leftActuator, undoManager: undoManager) }
            Button("Rumble on Right (light) Motor") { model.addRumble(on: .rightActuator, undoManager: undoManager) }
        } label: {
            Label("Add at Playhead", systemImage: "plus")
        }
        .menuStyle(.button).buttonStyle(.glass).fixedSize()
        .accessibilityIdentifier("composerAdd")
    }

    // MARK: Transport

    private var transport: some View {
        LabCard(title: "Transport", symbol: "play.circle") {
            VStack(alignment: .leading, spacing: 10) {
                ViewThatFits(in: .horizontal) {
                    playRow(compact: false)
                    playRow(compact: true)
                }
                // Full labels where they fit; icon-only Undo/Redo and a shorter zoom
                // slider at the minimum window width.
                ViewThatFits(in: .horizontal) {
                    editRow(compact: false)
                    editRow(compact: true)
                }
            }
        }
    }

    private func playRow(compact: Bool) -> some View {
        HStack(spacing: 10) {
            if model.playing {
                Button("Stop", systemImage: "stop.fill") { stop() }
                    .buttonStyle(.glassProminent).tint(.red)
            } else {
                Button("Play", systemImage: "play.fill") { play() }
                    .buttonStyle(.glassProminent)
                    .disabled(!session.canOperate || model.document.contentEnd <= 0)
                    .help("Play the pattern on the selected controller")
                    .accessibilityIdentifier("composerPlay")
            }
            Button("Preview", systemImage: "eye") { model.startPlayhead(length: model.playLength) }
                .buttonStyle(.glass)
                .disabled(model.playing)
                .help("Run the playhead without sending anything")
                .labelStyle(CompactableLabelStyle(compact: compact))
            Button("Apply at Playhead", systemImage: "scope") { applyAtPlayhead() }
                .buttonStyle(.glass)
                .disabled(!session.canOperate)
                .help("Send the trigger effects and lightbar colour in force at the playhead, for the test length")
                .labelStyle(CompactableLabelStyle(compact: compact))
            Spacer(minLength: 8)
            Text(Duration.seconds(model.playhead).formatted(.time(pattern: .minuteSecond(padMinuteToLength: 2, fractionalSecondsLength: 3)))).font(.title3.monospacedDigit())
                .accessibilityLabel("Playhead \(model.playhead.formatted(.number.precision(.fractionLength(2)))) seconds")
        }
    }

    private func editRow(compact: Bool) -> some View {
        HStack(spacing: compact ? 10 : 14) {
            Group {
                Button("Undo", systemImage: "arrow.uturn.backward") { undoManager?.undo() }
                    .disabled(!(undoManager?.canUndo ?? false))
                Button("Redo", systemImage: "arrow.uturn.forward") { undoManager?.redo() }
                    .disabled(!(undoManager?.canRedo ?? false))
            }
            .labelStyle(CompactableLabelStyle(compact: compact))
            Divider().frame(height: 18)
            Image(systemName: "minus.magnifyingglass").foregroundStyle(.secondary)
            Slider(value: $model.zoom, in: 40...maxZoom).frame(minWidth: compact ? 60 : 80, maxWidth: compact ? 120 : 180)
                .accessibilityLabel("Zoom")
            Image(systemName: "plus.magnifyingglass").foregroundStyle(.secondary)
            Divider().frame(height: 18)
            Toggle("Snap", isOn: $model.snapping).toggleStyle(.switch).controlSize(.small).fixedSize()
            Picker("Grid", selection: $model.grid) {
                Text("10 ms").tag(0.01); Text("50 ms").tag(0.05); Text("100 ms").tag(0.1); Text("250 ms").tag(0.25)
            }
            .labelsHidden().fixedSize().disabled(!model.snapping)
            if model.document.source != nil {
                Toggle("Onsets", isOn: $model.snapToOnsets).toggleStyle(.switch).controlSize(.small).fixedSize()
                    .disabled(!model.snapping)
                    .help("Snap to the source sound's onsets as well as the grid")
            }
            Spacer(minLength: 0)
        }
        .buttonStyle(.glass)
    }

    private var maxZoom: Double { max(41, min(600, 24_000 / max(1, model.document.duration + 1))) }

    // MARK: Preview

    private var preview: some View {
        let lightbar = model.document.lightbar(at: model.playhead)
        let triggers = model.document.triggers(at: model.playhead)
        return LabCard(title: "At the Playhead", symbol: "eye") {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(lightbar.map { Color(red: Double($0.red) / 255, green: Double($0.green) / 255, blue: Double($0.blue) / 255) } ?? Color.secondary.opacity(0.15))
                        .frame(width: 44, height: 18)
                        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.separator) }
                    Text(lightbar == nil ? "Lightbar unchanged" : "Lightbar").font(.callout)
                }
                LabeledContent("L2", value: triggers.left?.summary ?? "—")
                LabeledContent("R2", value: triggers.right?.summary ?? "—")
                Divider()
                if model.mix.clipped > 0 {
                    Label("\(model.mix.clipped) samples clip at full scale; lower intensities or gain.", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                }
                Text(model.mix.isSilent ? "The actuator tracks are silent." : "Play streams the waveform above (3 kHz) and sends trigger and lightbar changes on schedule. Felt result unverified on hardware.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                ForEach(model.notes, id: \.self) { note in
                    Label(note, systemImage: "info.circle").font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(.callout)
        }
    }

    // MARK: Sound and layers

    private var soundDropHint: some View {
        HStack(spacing: LabSpacing.xs) {
            Image(systemName: "waveform.badge.plus").foregroundStyle(ComposerPalette.source)
            Text("Drop a sound effect here to propose haptics from it and line them up with its waveform.")
                .font(.callout).foregroundStyle(.secondary)
            Spacer(minLength: LabSpacing.xs)
            Button("Choose Sound…") { importSound() }.buttonStyle(.glass).controlSize(.small)
        }
        .padding(.horizontal, LabSpacing.s).padding(.vertical, LabSpacing.xs)
        .background(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
    }

    private var layerBar: some View {
        HStack(spacing: LabSpacing.xs) {
            Image(systemName: "square.3.layers.3d").foregroundStyle(.secondary).accessibilityHidden(true)
            Text("Layers").font(.caption.weight(.medium)).foregroundStyle(.secondary)
            ForEach(model.document.layers, id: \.self) { layer in
                Button { model.select(layer: layer) } label: {
                    HStack(spacing: LabSpacing.xxs) {
                        Circle().fill(ComposerPalette.layerColor(layer)).frame(width: 8, height: 8)
                        Text(layer).lineLimit(1)
                    }
                }
                .buttonStyle(.plain).font(.caption)
                .padding(.horizontal, LabSpacing.xs).padding(.vertical, 3)
                .background(.quaternary, in: .capsule)
                .help("Select every event of this layer; then drag or nudge it as one")
            }
            Spacer(minLength: LabSpacing.xs)
            if model.selectedIDs.count > 1 {
                Text("\(model.selectedIDs.count) events selected · ← → nudge, ⌥ for 1 ms").font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.tail).layoutPriority(-1)
            }
        }
    }

    private func importSound() {
        guard let url = SoundFiles.choose() else { return }
        presentProposal(for: url)
    }

    private func presentProposal(for url: URL) {
        let p = SoundProposalModel(url: url)
        p.onFirstAnalysis = { [weak session = session] in session?.sounds?.play(.analysisComplete) }
        proposal = p
    }

    private func handleDrop(_ urls: [URL]) -> Bool {
        guard let url = urls.first else { return false }
        if SoundFiles.isSound(url) { presentProposal(for: url); return true }
        if url.pathExtension.lowercased() == HapticPattern.fileExtension {
            run {
                let p = try HapticPattern(contentsOf: url)
                model.addLayer(p, name: p.name, at: model.snap(model.playhead), clipBase: url.deletingLastPathComponent(), undoManager: undoManager)
            }
            return true
        }
        return false
    }

    private func addPatternLayerFromFile() throws {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.tactilePattern]
        panel.allowsMultipleSelection = false
        panel.message = String(localized: "Choose a pattern to add at the playhead as a layer.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let p = try HapticPattern(contentsOf: url)
        model.addLayer(p, name: p.name, at: model.snap(model.playhead), clipBase: url.deletingLastPathComponent(), undoManager: undoManager)
    }

    // MARK: Actions

    private func play() {
        run {
            let pattern = model.playbackPattern
            let length = model.playLength
            // The session holds one test length for every operation; play for
            // the pattern's length, then put the user's setting back.
            let previous = session.duration
            session.duration = length
            let events = pattern.tracks.filter { !$0.isMuted }.reduce(0) { $0 + $1.events.count }
            session.perform(.pattern(pattern), name: "Composer", settings: "pattern=\(model.document.name); length=\(String(format: "%.3f", length))s; \(events) events; HapticPattern schema \(pattern.schemaVersion)")
            session.duration = previous
            if session.activeOperation == "Composer" { model.startPlayhead(length: length) }
        }
    }

    private func stop() {
        model.stopPlayhead()
        Task { await session.stopAll() }
    }

    private func applyAtPlayhead() {
        let t = model.document.triggers(at: model.playhead)
        do {
            var state = OutputState()
            state.leftTrigger = try (t.left ?? .off).effect()
            state.rightTrigger = try (t.right ?? .off).effect()
            state.lightbar = model.document.lightbar(at: model.playhead)?.color
            session.perform(.output(state), name: "Composer state at playhead",
                            settings: "t=\(String(format: "%.3f", model.playhead))s; L2=\(t.left?.summary ?? "off"); R2=\(t.right?.summary ?? "off")")
        } catch { session.showError(error) }
    }

    private func run(_ body: () throws -> Void) {
        do { try body() } catch { session.showError(error) }
    }
}

/// Title and icon, or icon only (the title stays the accessibility label).
struct CompactableLabelStyle: LabelStyle {
    var compact: Bool
    func makeBody(configuration: Configuration) -> some View {
        if compact {
            Label(configuration).labelStyle(.iconOnly)
        } else {
            Label(configuration).labelStyle(.titleAndIcon)
        }
    }
}
