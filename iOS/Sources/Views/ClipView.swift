import SwiftUI
import HapticPreviewKit
import TactileHaptics

/// One clip: its events per side, the rendered envelope, mode and gain, Play, Loop and a rating card.
struct ClipView: View {
    @Environment(AppModel.self) private var model
    let clip: LoadedClip
    let title: String
    @State private var mode: PlaybackMode = .native
    @State private var loop = false
    @State private var preview: HapticPreview?
    @State private var felt = true
    @State private var strength = 3
    @State private var match = 3
    @State private var notes = ""

    var body: some View {
        @Bindable var model = model
        List {
            if !clip.playbackModes.isEmpty {
                Section("Play") {
                    Picker("Mode", selection: $mode) {
                        ForEach(clip.playbackModes, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if clip.playbackModes == [.rendered] {
                        Text("A sampled clip can only be followed in rendered mode.").font(.footnote).foregroundStyle(.secondary)
                    }
                    LabeledContent("Haptic gain") {
                        Slider(value: $model.hapticGain, in: 0...1).accessibilityIdentifier("hapticGain")
                    }
                    Toggle("Loop", isOn: $loop)
                    Button("Play", systemImage: "play.fill") { model.play(clip, mode: mode, loop: loop) }
                        .accessibilityIdentifier("playClip")
                    if let report = model.lastReport, report.clipName == clip.name {
                        if let playback = report.playback {
                            Text("Played with the \(playback.player.rawValue) player on \(playback.splitHandles ? "the left and right handles" : "the default locality").")
                                .font(.footnote).accessibilityIdentifier("playbackSummary")
                        }
                        ForEach(report.notes, id: \.self) { Text($0).font(.footnote).foregroundStyle(.secondary) }
                    }
                }
            } else {
                Section { Text("Open trigger effects on the Trigger screen.").foregroundStyle(.secondary) }
            }
            if let preview, preview.frameCount > 0 {
                Section("Rendered signal") {
                    EnvelopeChart(preview: preview).frame(height: 90)
                    Text("\(String(format: "%.2f", preview.duration)) s at 3 kHz, left above right.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section("Events") {
                ForEach(ClipLoader.timeline(clip)) { row in
                    HStack {
                        Text(String(format: "%.3f s", row.time)).monospacedDigit().foregroundStyle(.secondary)
                        Text(row.label)
                        Spacer()
                        Text(row.lane).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            Section("Rating") {
                Toggle("Felt", isOn: $felt)
                Stepper("Strength \(strength) of 5", value: $strength, in: 1...5)
                Stepper("Feels like it should \(match) of 5", value: $match, in: 1...5)
                TextField("Notes", text: $notes, axis: .vertical)
                Button("Save rating") {
                    model.rate(clip, mode: clip.playbackModes.isEmpty ? "trigger" : mode.rawValue, felt: felt, strength: strength,
                               match: match, notes: notes)
                    notes = ""
                }
                .accessibilityIdentifier("saveRating")
                if let last = model.review.lastRating(clipSHA256: clip.sha256) {
                    Text("Last rating: \(last.felt ? "felt" : "not felt"), strength \(last.strength), match \(last.match).")
                        .font(.footnote).foregroundStyle(.secondary).accessibilityIdentifier("lastRating")
                }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            mode = clip.playbackModes.first ?? .native
            preview = model.envelope(of: clip)
        }
    }
}

/// The rendered signal as min and max per column, left side above right.
struct EnvelopeChart: View {
    let preview: HapticPreview

    var body: some View {
        Canvas { context, size in
            let columns = max(1, Int(size.width))
            for (index, side) in [HapticSide.left, .right].enumerated() {
                let middle = size.height * (index == 0 ? 0.25 : 0.75)
                let scale = size.height * 0.24
                var path = Path()
                for (column, peak) in preview.peaks(bucketCount: columns, channel: side).enumerated() {
                    path.move(to: CGPoint(x: CGFloat(column), y: middle - CGFloat(peak.max) * scale))
                    path.addLine(to: CGPoint(x: CGFloat(column), y: middle - CGFloat(peak.min) * scale + 0.5))
                }
                context.stroke(path, with: .color(index == 0 ? .blue : .orange), lineWidth: 1)
            }
        }
        .accessibilityLabel("Rendered signal for the left and right sides")
    }
}
