import SwiftUI
import CompanionFormat
import HapticPreviewKit

/// Review export, the side-by-side session, paired Macs and settings.
struct MoreView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            Section("Review") {
                LabeledContent("Ratings", value: "\(model.review.ratings.count)").accessibilityIdentifier("ratingCount")
                LabeledContent("Trigger sweeps", value: "\(model.review.sweeps.count)")
                LabeledContent("Side-by-side notes", value: "\(model.review.sideBySide.count)")
                Button("Export Review Bundle") { model.exportReview() }
                    .disabled(model.review.isEmpty)
                    .accessibilityIdentifier("exportReview")
                if let url = model.lastExportURL {
                    Text(url.lastPathComponent).font(.footnote).accessibilityIdentifier("exportedBundle")
                    ShareLink("Send Bundle to the Mac", item: url)
                }
                Text("Ratings are notes for you, not calibration results.").font(.footnote).foregroundStyle(.secondary)
            }
            Section {
                NavigationLink("Side by Side with the Mac") { SideBySideView() }.accessibilityIdentifier("sideBySide")
                NavigationLink("Macs") { MacsView() }.accessibilityIdentifier("macs")
                NavigationLink("Settings") { SettingsView() }.accessibilityIdentifier("settings")
            }
        }
        .navigationTitle("More")
    }
}

/// Walks the Rumble, Triggers and Haptics rows: play on the phone, play on the Mac, say whether they match.
struct SideBySideView: View {
    @Environment(AppModel.self) private var model
    @State private var index = 0
    @State private var notes = ""

    private var steps: [SideBySideStep] { SideBySide.steps(from: model.allClips) }

    var body: some View {
        let steps = steps
        List {
            if index < steps.count {
                let step = steps[index]
                Section("\(step.row.rawValue), clip \(index + 1) of \(steps.count)") {
                    Text(step.title).font(.headline).accessibilityIdentifier("sideBySideClip")
                    Button("1. Play on iPhone") { play(step) }.accessibilityIdentifier("sideBySidePlay")
                    Text("2. " + step.macInstruction)
                    TextField("Notes", text: $notes, axis: .vertical)
                }
                Section("3. How does the Mac compare?") {
                    ForEach(SideBySideEntry.Verdict.allCases, id: \.self) { verdict in
                        Button(verdict.rawValue.capitalized) {
                            model.stopAll()
                            model.record(SideBySideEntry(row: step.row.rawValue, clipName: step.title, clipSHA256: step.clip.sha256,
                                                         verdict: verdict, notes: notes, recordedAt: Date()))
                            notes = ""
                            index += 1
                        }
                        .accessibilityIdentifier("verdict-\(verdict.rawValue)")
                    }
                    Button("Skip This Clip") { model.stopAll(); index += 1 }
                }
            } else {
                Section("Note for hardware-acceptance.md") {
                    Text(model.sideBySideNote).font(.footnote.monospaced()).accessibilityIdentifier("sideBySideNote")
                    ShareLink("Share Note", item: model.sideBySideNote)
                    Button("Start Again") { index = 0 }
                }
            }
            Section {
                Text("The phone plays through Apple's driver, not Tactile's HID path. This session produces a note; it never marks a row Pass.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Side by Side")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func play(_ step: SideBySideStep) {
        if case let .triggers(document) = step.clip.content, let entry = try? document.entry(id: step.effectID) {
            Task { await model.applyTrigger(entry.spec, sides: [entry.side ?? .right]) }
        } else if let mode = step.clip.playbackModes.first {
            model.play(step.clip, mode: mode)
        }
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmsDelete = false

    var body: some View {
        @Bindable var model = model
        Form {
            Section("Playback") {
                LabeledContent("Trigger gain \(Int((model.triggerGain * 100).rounded()))%") {
                    Slider(value: $model.triggerGain, in: TriggerMapper.gainRange)
                }
                .disabled(model.calibration.isSessionActive)
                LabeledContent("Haptic gain \(Int((model.hapticGain * 100).rounded()))%") {
                    Slider(value: $model.hapticGain, in: 0...1)
                }
                Toggle("Try the advanced player first", isOn: $model.preferAdvancedPlayer)
                Text("The basic Core Haptics player is the default. If the advanced player fails, the basic one plays and the clip screen says which one played.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Storage") {
                LabeledContent("Used", value: ByteCountFormatter.string(fromByteCount: Int64(model.storageBytes), countStyle: .file))
                    .accessibilityIdentifier("storageUsed")
                Button("Delete All", role: .destructive) { confirmsDelete = true }.accessibilityIdentifier("deleteAll")
            }
            Section("About") {
                Button("Show the First-Run Notes") { model.hasSeenFirstRun = false }
            }
        }
        .navigationTitle("Settings")
        .confirmationDialog("Delete imported clips, calibration pairs, answers, ratings and exports from this phone?",
                            isPresented: $confirmsDelete, titleVisibility: .visible) {
            Button("Delete All", role: .destructive) { model.deleteAll() }
        }
    }
}
