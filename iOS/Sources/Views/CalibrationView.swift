import SwiftUI
import UniformTypeIdentifiers
import CompanionFormat
import HapticPreviewKit

/// Hosts one paired trial at a time: A, B, replay, then A, B, no preference or skip. No setting names are shown.
struct CalibrationView: View {
    @Environment(AppModel.self) private var model
    @State private var session = ""
    @State private var isImporting = false
    @State private var feltBoth = false

    var body: some View {
        @Bindable var model = model
        List {
            Section("Session") {
                TextField("Session folder name", text: $session)
                    .textInputAutocapitalization(.never)
                    .disabled(model.calibration.isSessionActive)
                    .accessibilityIdentifier("sessionName")
                if let gain = model.calibration.lockedGain {
                    LabeledContent("Gain, held for the session", value: "\(Int((gain * 100).rounded()))%")
                        .accessibilityIdentifier("lockedGain")
                    Button("End Session", role: .destructive) { model.endCalibration() }
                } else {
                    Text("The trigger gain set on the Trigger screen (\(Int((model.triggerGain * 100).rounded()))%) is held from the first pair until you end the session.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Button("Open Pair Folder", systemImage: "folder") { isImporting = true }
                    .disabled(session.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("openPair")
                Toggle("Allow approximate trials", isOn: $model.allowsApproximateTrials)
                Text("Only adaptive-trigger pairs are reproduced faithfully. Sampled clips are skipped unless you allow them; allowed ones are marked approximate in the answer.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let trial = model.calibration.trial {
                Section("Trial \(trial.number)") {
                    if trial.fidelity == .approximate {
                        Label("Approximate: this pair is followed through Core Haptics, not played as designed.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange).accessibilityIdentifier("approximateTrial")
                    }
                    HStack {
                        ForEach(CalibrationTrial.Alternative.allCases, id: \.self) { alternative in
                            Button(model.calibration.played.contains(alternative) ? "Replay \(alternative.rawValue)" : "Play \(alternative.rawValue)") {
                                Task { await model.playAlternative(alternative) }
                            }
                            .buttonStyle(.borderedProminent)
                            .frame(maxWidth: .infinity)
                            .accessibilityIdentifier("play\(alternative.rawValue)")
                        }
                    }
                    Button("Release Trigger") { model.calibration.release(); model.refreshReadbacks() }
                    if let result = model.calibration.lastResult {
                        Text(result.message).font(.footnote).foregroundStyle(.secondary).accessibilityIdentifier("trialReadback")
                    }
                }
                Section("Answer") {
                    Toggle("I felt both A and B", isOn: $feltBoth).accessibilityIdentifier("feltBoth")
                    let ready = feltBoth && model.calibration.played.count == 2
                    HStack {
                        Button("A") { answer(.a) }.accessibilityIdentifier("answerA")
                        Button("B") { answer(.b) }.accessibilityIdentifier("answerB")
                        Button("No preference") { answer(.tie) }.accessibilityIdentifier("answerTie")
                    }
                    .buttonStyle(.bordered)
                    .disabled(!ready)
                    Button("Skip", role: .destructive) { feltBoth = false; answer(.skip) }.accessibilityIdentifier("answerSkip")
                    Text("Each answer is final.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            if let url = model.lastAnswerURL {
                Section("Last answer") {
                    Text(url.lastPathComponent).accessibilityIdentifier("answerFile")
                    ShareLink("Send Answer to the Mac", item: url)
                    Text("On the Mac, hand this file to Haptic Composer's calibrate answer command. Composer checks the pair hash against its session.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Calibration")
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.folder]) { result in
            if case let .success(url) = result {
                feltBoth = false
                model.openPair(url, session: session.trimmingCharacters(in: .whitespaces))
            }
        }
    }

    private func answer(_ choice: CalibrationAnswer.Choice) {
        model.answer(choice, feltBoth: choice == .skip ? false : feltBoth)
        feltBoth = false
    }
}
