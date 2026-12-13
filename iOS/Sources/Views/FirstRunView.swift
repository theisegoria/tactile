import SwiftUI

/// What the app does, where its files go, and what this phone can drive.
struct FirstRunView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationStack {
            List {
                Section("What this app does") {
                    Text("Plays Tactile patterns, Haptic Composer's baked clips and adaptive-trigger effects on a DualSense paired to this iPhone, through Apple's GameController driver and Core Haptics.")
                    Text("Core Haptics plays events, not waveforms. A clip that feels right here is a reference for the Mac, not proof of how it feels in a game.")
                }
                Section("What it records") {
                    Text("Your ratings and notes, answers to calibration trials, and trigger positions while you record a sweep. Nothing else.")
                }
                Section("Where it goes") {
                    Text("Everything stays in this app's Documents folder, protected while the phone is locked. It leaves the phone only when you share a file or send it to a Mac you have paired. There are no analytics, no network calls other than that local link, and no location.")
                }
                Section("This phone") {
                    LabeledContent("DualSense", value: model.status.isConnected ? "yes" : "not connected")
                    LabeledContent("Adaptive triggers", value: model.status.hasAdaptiveTriggers ? "yes" : "no")
                        .accessibilityIdentifier("capabilityTriggers")
                    LabeledContent("Separate left and right haptics", value: model.status.hasSplitHandles ? "yes" : "no")
                    if model.isReplay {
                        Text("Running on replay: a stand-in controller that records what it is asked to do.")
                            .foregroundStyle(.secondary)
                    } else if !model.status.isConnected {
                        Text("Pair a DualSense or DualSense Edge in Settings › Bluetooth.").foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Haptic Preview")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Continue") { model.hasSeenFirstRun = true }.accessibilityIdentifier("firstRunContinue")
                }
            }
        }
        .interactiveDismissDisabled()
    }
}
