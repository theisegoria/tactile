import SwiftUI
import Tactile

/// Sound to Haptics: the dropped sound's waveform with the proposed haptic
/// events over it, the analysis settings, the proposed trigger effect, and
/// Add to Composer / Save. Analysis is offline; nothing is played.
struct SoundToHapticsSheet: View {
    @Bindable var proposal: SoundProposalModel
    /// Adds the proposal to the Composer (the sheet closes after).
    var add: (SoundProposalModel) -> Void
    var saved: () -> Void = {}
    var failed: (any Error) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: LabSpacing.m) {
            header
            waveformCard
            HStack(alignment: .top, spacing: LabSpacing.m) {
                settingsCard.frame(maxWidth: .infinity)
                summaryCard.frame(width: 300)
            }
            footer
        }
        .padding(LabSpacing.l)
        .frame(width: 900)
        .frame(minHeight: 640)
        .task { proposal.start() }
        .onDisappear { proposal.cancel() }
        .accessibilityIdentifier("soundToHapticsSheet")
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: LabSpacing.xxs) {
                Text("Sound to Haptics").font(.title2.weight(.semibold))
                Text("Onsets become clicks and thuds, the envelope becomes rumble, and the sound’s brightness sets the frequency. Everything stays editable in the Composer.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: LabSpacing.l)
            Label(proposal.url.lastPathComponent, systemImage: "waveform").font(.callout).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Waveform

    private var waveformCard: some View {
        LabCard(title: "Sound and Proposal", symbol: "waveform.badge.magnifyingglass") {
            ZStack {
                if let analysis = proposal.analysis {
                    VStack(alignment: .leading, spacing: LabSpacing.xs) {
                        SourceWaveform(analysis: analysis)
                            .frame(height: 110)
                            .overlay(alignment: .topLeading) { legend }
                        ProposalLane(pattern: proposal.pattern, preview: proposal.preview, duration: max(analysis.duration, proposal.pattern?.duration ?? 0))
                            .frame(height: 64)
                        HStack {
                            Text("0 s")
                            Spacer()
                            Text(analysis.duration.formatted(.number.precision(.fractionLength(2))) + " s")
                        }
                        .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    .opacity(proposal.isWorking ? 0.5 : 1)
                } else if case .failed(let message) = proposal.phase {
                    ContentUnavailableView {
                        Label("Can’t Analyse This Sound", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(message)
                    } actions: {
                        Button("Try Again") { proposal.start() }.buttonStyle(.glass)
                    }
                    .frame(height: 190)
                } else {
                    Color.clear.frame(height: 190)
                }
                if proposal.isWorking { progress }
            }
        }
    }

    private var legend: some View {
        HStack(spacing: LabSpacing.s) {
            Label("Click", systemImage: "line.diagonal").foregroundStyle(ComposerPalette.click)
            Label("Thud", systemImage: "line.diagonal").foregroundStyle(ComposerPalette.thud)
        }
        .labelStyle(.titleAndIcon)
        .font(.caption2.weight(.medium))
        .padding(LabSpacing.xxs)
        .background(.background.opacity(0.7), in: .rect(cornerRadius: 4))
        .accessibilityElement(children: .combine)
    }

    private var progress: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { context in
            HStack(spacing: LabSpacing.s) {
                ProgressView().controlSize(.small)
                VStack(alignment: .leading, spacing: 2) {
                    Text(proposal.phase == .decoding ? "Decoding…" : "Analysing…").font(.callout.weight(.medium))
                    let left = proposal.remaining(at: context.date)
                    Text(left > 0.05 ? "About \(left.formatted(.number.precision(.fractionLength(1)))) s left" : "Almost done")
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                Button("Cancel") { proposal.cancel() }.buttonStyle(.glass).controlSize(.small)
            }
            .padding(.horizontal, LabSpacing.m).padding(.vertical, LabSpacing.xs)
            .glassEffect(.regular, in: .capsule)
        }
    }

    // MARK: Settings

    private var settingsCard: some View {
        LabCard(title: "Analysis", symbol: "slider.horizontal.3") {
            Grid(alignment: .leading, horizontalSpacing: LabSpacing.s, verticalSpacing: LabSpacing.xs) {
                GridRow {
                    Text("Sensitivity")
                    Slider(value: $proposal.settings.sensitivity, in: 0...1) {
                        Text("Sensitivity")
                    } minimumValueLabel: { Image(systemName: "tortoise").accessibilityLabel("Fewer onsets") }
                      maximumValueLabel: { Image(systemName: "hare").accessibilityLabel("More onsets") }
                      .labelsHidden()
                    Text(proposal.settings.sensitivity.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit().frame(width: 44, alignment: .trailing)
                }
                GridRow {
                    Text("Minimum gap")
                    Slider(value: $proposal.settings.minimumOnsetGap, in: 0.02...0.25) { Text("Minimum gap") }.labelsHidden()
                    Text("\(Int((proposal.settings.minimumOnsetGap * 1000).rounded())) ms").monospacedDigit().frame(width: 44, alignment: .trailing)
                }
                GridRow {
                    Text("Onset strength")
                    Slider(value: $proposal.settings.onsetGain, in: 0...2) { Text("Onset strength") }.labelsHidden()
                    Text(proposal.settings.onsetGain.formatted(.number.precision(.fractionLength(2)))).monospacedDigit().frame(width: 44, alignment: .trailing)
                }
                Divider().gridCellColumns(3)
                GridRow {
                    Text("Body")
                    Picker("Body", selection: $proposal.settings.bodyStyle) {
                        Text("Rumble").tag(AudioHapticSettings.BodyStyle.rumble)
                        Text("Tones").tag(AudioHapticSettings.BodyStyle.tone)
                        Text("None").tag(AudioHapticSettings.BodyStyle.none)
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    .gridCellColumns(2)
                }
                GridRow {
                    Text("Body strength")
                    Slider(value: $proposal.settings.bodyGain, in: 0...2) { Text("Body strength") }.labelsHidden()
                        .disabled(proposal.settings.bodyStyle == .none)
                    Text(proposal.settings.bodyGain.formatted(.number.precision(.fractionLength(2)))).monospacedDigit().frame(width: 44, alignment: .trailing)
                }
                GridRow {
                    Text("Trigger")
                    Toggle("Propose a trigger effect for sharp transients", isOn: $proposal.settings.proposeTrigger)
                        .toggleStyle(.switch).controlSize(.small)
                        .gridCellColumns(2)
                }
            }
            .font(.callout)
        }
    }

    // MARK: Summary

    private var summaryCard: some View {
        LabCard(title: "Proposal", symbol: "sparkles") {
            VStack(alignment: .leading, spacing: LabSpacing.xs) {
                if let a = proposal.analysis, let p = proposal.pattern {
                    let clicks = a.onsets.filter { $0.kind == .click }.count
                    LabeledContent("Clicks", value: "\(clicks)")
                    LabeledContent("Thuds", value: "\(a.onsets.count - clicks)")
                    LabeledContent("Body events", value: "\(p.tracks.first { $0.id == AudioHapticAnalysis.ProposalTrack.body.rawValue }?.events.count ?? 0)")
                    Divider()
                    if let t = proposal.trigger {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(TriggerDesign(spec: t.spec).summary).font(.callout.weight(.medium))
                                if let notes = t.notes { Text(notes).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                            }
                        } icon: { Image(systemName: "r2.button.angledtop.vertical.right").foregroundStyle(LabPalette.resistance) }
                    } else {
                        Text(proposal.settings.proposeTrigger ? "No weapon-like transient: no trigger effect proposed." : "Trigger proposal is off.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    Text("Analysing…").foregroundStyle(.secondary)
                }
                Divider()
                Text("Proposed from the audio alone; how it feels is unverified until you play it on a controller.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .font(.callout)
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: LabSpacing.xs) {
            Button("Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Spacer()
            GlassEffectContainer(spacing: LabSpacing.xs) {
                HStack(spacing: LabSpacing.xs) {
                    Button("Save Pattern…", systemImage: "square.and.arrow.down") {
                        do { if try proposal.savePattern() { saved() } } catch { failed(error) }
                    }
                    .buttonStyle(.glass)
                    .disabled(proposal.pattern == nil)
                    Button("Save Trigger…", systemImage: "l2.button.angledtop.vertical.left") {
                        do { if try proposal.saveTrigger() { saved() } } catch { failed(error) }
                    }
                    .buttonStyle(.glass)
                    .disabled(proposal.trigger == nil)
                    .help(proposal.trigger == nil ? "No trigger effect was proposed for this sound" : "Save the proposed trigger effect as a .tactiletrigger document")
                    Button("Add to Composer", systemImage: "plus") { add(proposal); dismiss() }
                        .buttonStyle(.glassProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(proposal.pattern == nil || proposal.isWorking)
                        .accessibilityIdentifier("soundAddToComposer")
                }
            }
        }
    }
}

/// The proposed events over their rendered actuator signal (both grips mixed).
struct ProposalLane: View {
    let pattern: HapticPattern?
    let preview: HapticPreview?
    let duration: Double

    var body: some View {
        Canvas { context, size in
            guard duration > 0 else { return }
            func x(_ t: Double) -> CGFloat { CGFloat(t / duration) * size.width }
            context.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 6), with: .color(.secondary.opacity(0.08)))
            // Rendered signal (min/max).
            if let preview, preview.frameCount > 0 {
                let columns = max(1, Int(size.width / 2))
                let peaks = preview.peaks(bucketCount: columns)
                let mid = size.height / 2
                var path = Path()
                let visible = min(1, preview.duration / duration)
                for (k, p) in peaks.enumerated() {
                    let px = CGFloat(k) / CGFloat(columns) * size.width * CGFloat(visible)
                    path.move(to: CGPoint(x: px, y: mid - CGFloat(p.max) * mid * 0.9))
                    path.addLine(to: CGPoint(x: px, y: mid - CGFloat(p.min) * mid * 0.9 + 0.5))
                }
                context.stroke(path, with: .color(LabPalette.vibration.opacity(0.55)), lineWidth: 1)
            }
            guard let pattern else { return }
            for track in pattern.tracks where !track.isMuted {
                for e in track.events {
                    switch e.action {
                    case let .rumble(r, d):
                        let h = CGFloat(max(r.left, r.right)) / 255 * size.height * 0.45
                        let rect = CGRect(x: x(e.time), y: size.height - h, width: max(1, x(e.time + d) - x(e.time)), height: h)
                        context.fill(Path(rect), with: .color(ComposerPalette.color(.leftActuator).opacity(0.35)))
                    case let .effect(effect, _):
                        let isThud: Bool = if case .impact = effect { true } else { false }
                        let rect = CGRect(x: x(e.time) - 1.5, y: 2, width: 3, height: size.height * 0.5)
                        context.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(isThud ? ComposerPalette.thud : ComposerPalette.click))
                    case .trigger(_, let spec):
                        guard spec != .off else { continue }
                        let end = track.events.first { $0.time > e.time }?.time ?? duration
                        let rect = CGRect(x: x(e.time), y: size.height - 5, width: max(2, x(end) - x(e.time)), height: 4)
                        context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(ComposerPalette.color(.triggers)))
                    default:
                        break
                    }
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(Text("Proposed haptic events: \(pattern?.tracks.reduce(0) { $0 + $1.events.count } ?? 0)"))
    }
}
