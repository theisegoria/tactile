import SwiftUI
import HapticPreviewKit
import TactileCore

/// Connection, battery, localities, trigger modes read back, and a test buzz per side.
struct ControllerView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            Section("Connection") {
                LabeledContent("State", value: model.status.isConnected ? "Connected" : "Not connected")
                    .accessibilityIdentifier("connectionState")
                if model.status.isConnected {
                    LabeledContent("Controller", value: model.status.name)
                    LabeledContent("Battery", value: battery)
                }
                if model.isReplay {
                    Text("Replay: no hardware is driven. Calls are recorded instead.").foregroundStyle(.secondary)
                    LabeledContent("Recorded calls", value: "\(model.outputCallCount)").accessibilityIdentifier("recordedCalls")
                }
            }
            Section("Haptics") {
                LabeledContent("Localities", value: model.status.localities.isEmpty ? "none" : model.status.localities.joined(separator: ", "))
                Text(model.status.hasSplitHandles
                     ? "Left and right handles play separately."
                     : "This controller lists no separate handles, so both sides play on its default locality.")
                    .foregroundStyle(.secondary)
                HStack {
                    Button("Buzz left") { model.testBuzz(.left); model.refreshReadbacks() }.accessibilityIdentifier("buzzLeft")
                    Spacer()
                    Button("Buzz right") { model.testBuzz(.right); model.refreshReadbacks() }.accessibilityIdentifier("buzzRight")
                }
                .buttonStyle(.bordered)
                .disabled(!model.status.isConnected)
            }
            Section("Triggers") {
                ForEach(TriggerSide.allCases, id: \.self) { side in
                    let readback = model.readbacks[side]
                    LabeledContent(side == .left ? "L2" : "R2",
                                   value: readback.map { "\($0.mode.rawValue), \($0.status)" } ?? "not readable")
                }
            }
            Section {
                Text("The player and mute LEDs, the speaker, the microphone and audio-driven haptics are not available through GameController.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Controller")
        .task {
            // Trigger mode and battery change on the controller's side; poll them while the screen shows.
            while !Task.isCancelled {
                model.refreshReadbacks()
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    private var battery: String {
        guard let level = model.status.batteryLevel else { return "not reported" }
        return "\(Int((level * 100).rounded()))%" + (model.status.batteryState.map { ", \($0)" } ?? "")
    }
}
