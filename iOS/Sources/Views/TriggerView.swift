import SwiftUI
import HapticPreviewKit
import TactileCore

/// Pick an effect, apply it to L2, R2 or both, watch the arm position over the designed curve, record a sweep.
struct TriggerView: View {
    @Environment(AppModel.self) private var model
    @State private var selection: String = "preset/weaponTrigger"
    @State private var target = Target.right

    enum Target: String, CaseIterable {
        case left = "L2", right = "R2", both = "Both"

        var sides: [TriggerSide] {
            switch self {
            case .left: [.left]
            case .right: [.right]
            case .both: [.left, .right]
            }
        }
    }

    private var choice: TriggerChoice? { model.triggerChoices.first { $0.id == selection } }

    var body: some View {
        @Bindable var model = model
        List {
            Section("Effect") {
                Picker("Effect", selection: $selection) {
                    ForEach(groups, id: \.self) { group in
                        Section(group) {
                            ForEach(model.triggerChoices.filter { $0.group == group }) { Text($0.title).tag($0.id) }
                        }
                    }
                }
                .accessibilityIdentifier("effectPicker")
                Picker("Trigger", selection: $target) {
                    ForEach(Target.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                LabeledContent("Gain \(Int((model.triggerGain * 100).rounded()))%") {
                    Slider(value: $model.triggerGain, in: TriggerMapper.gainRange).accessibilityIdentifier("triggerGain")
                }
                .disabled(model.calibration.isSessionActive)
                if model.calibration.isSessionActive {
                    Text("The gain is held for the calibration session.").font(.footnote).foregroundStyle(.secondary)
                }
                if let choice, case let .unavailable(reason) = TriggerMapper.map(choice.spec, gain: model.triggerGain) {
                    Text(reason).font(.footnote).foregroundStyle(.orange).accessibilityIdentifier("triggerUnavailable")
                }
                HStack {
                    Button("Apply") {
                        guard let choice else { return }
                        Task { await model.applyTrigger(choice.spec, sides: target.sides) }
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("applyTrigger")
                    Spacer()
                    Button("Off") { Task { await model.applyTrigger(.off, sides: TriggerSide.allCases) } }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("triggerOff")
                }
            }
            Section("Read-back") {
                ForEach(TriggerSide.allCases, id: \.self) { side in
                    if let result = model.triggerResults[side] {
                        LabeledContent(side == .left ? "L2" : "R2", value: result.message)
                            .accessibilityIdentifier(side == .left ? "readbackLeft" : "readbackRight")
                    }
                }
                if model.triggerResults.isEmpty { Text("Nothing applied yet.").foregroundStyle(.secondary) }
            }
            if let choice {
                Section("Travel") {
                    ForEach(target.sides, id: \.self) { side in
                        VStack(alignment: .leading) {
                            Text(side == .left ? "L2" : "R2").font(.footnote)
                            TriggerCurveView(curve: choice.spec.curve, gain: Double(model.triggerGain),
                                             position: position(for: side))
                                .frame(height: 70)
                        }
                    }
                    Text("The bar is the arm position; the shape under it is the designed resistance at this gain.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("Sweep") {
                    if model.isRecordingSweep {
                        Button("Stop Recording") { model.finishSweep() }.accessibilityIdentifier("stopSweep")
                        Text("\(model.sweepSamples.count) samples").accessibilityIdentifier("sweepSamples")
                    } else {
                        Button("Record Sweep") { model.startSweep(choice, side: target.sides.last ?? .right) }
                            .accessibilityIdentifier("recordSweep")
                        Text("Apply the effect, start recording, then pull the trigger slowly.").font(.footnote).foregroundStyle(.secondary)
                    }
                    LabeledContent("Sweeps saved", value: "\(model.review.sweeps.count)").accessibilityIdentifier("sweepCount")
                }
            }
        }
        .navigationTitle("Trigger")
        .task {
            // The arm position has no change notification of its own; read it while the screen shows.
            while !Task.isCancelled {
                model.refreshReadbacks()
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    private var groups: [String] {
        var seen = Set<String>()
        return model.triggerChoices.map(\.group).filter { seen.insert($0).inserted }
    }

    private func position(for side: TriggerSide) -> Double {
        if model.isRecordingSweep, let sample = model.sweepSamples.last { return sample.armPosition }
        return Double(model.readbacks[side]?.armPosition ?? 0)
    }
}

/// The designed resistance per zone with the live arm position over it.
struct TriggerCurveView: View {
    let curve: TriggerCurve
    let gain: Double
    let position: Double

    var body: some View {
        Canvas { context, size in
            let zones = curve.zoneResistance.count
            let width = size.width / CGFloat(max(zones, 1))
            for (index, resistance) in curve.zoneResistance.enumerated() {
                let amplitude = curve.zoneAmplitude[index]
                let height = CGFloat(max(resistance, amplitude) * gain) * size.height
                let rect = CGRect(x: CGFloat(index) * width, y: size.height - height, width: width - 1, height: height)
                context.fill(Path(rect), with: .color(amplitude > resistance ? .purple.opacity(0.5) : .blue.opacity(0.5)))
            }
            let x = CGFloat(min(max(position, 0), 1)) * size.width
            context.fill(Path(CGRect(x: x - 1.5, y: 0, width: 3, height: size.height)), with: .color(.primary))
            context.stroke(Path(CGRect(origin: .zero, size: size)), with: .color(.secondary.opacity(0.4)))
        }
        .accessibilityLabel("Designed resistance with the arm at \(Int((position * 100).rounded())) percent")
    }
}
