import SwiftUI
import Tactile

/// Diagnostics › Timing: the per-route latency a game schedules haptics
/// against, each value labelled with where it comes from, and the export.
struct TimingProfileCard: View {
    var session: LabSession
    @Bindable var model: TimingProfileModel

    var body: some View {
        LabCard(title: "Timing profile", symbol: "stopwatch",
                subtitle: "What a game needs to line haptics up with its audio. Values not yet measured stay empty, never zero.") {
            Picker("Route", selection: $model.transport) {
                Text("Bluetooth").tag(TimingRoute.Transport.bluetooth)
                Text("USB").tag(TimingRoute.Transport.usb)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
        } content: {
            VStack(alignment: .leading, spacing: LabSpacing.s) {
                if let route = model.route {
                    Text(route.path).font(.callout).foregroundStyle(.secondary)
                    Grid(alignment: .leading, horizontalSpacing: LabSpacing.m, verticalSpacing: LabSpacing.xs) {
                        ForEach(model.rows, id: \.label) { row in
                            GridRow {
                                Text(row.label)
                                Text(row.value.value.map { LabFormat.ms($0, digits: 2) } ?? "—")
                                    .monospacedDigit().gridColumnAlignment(.trailing)
                                    .foregroundStyle(row.value.isKnown ? .primary : .secondary)
                                TimingStatusBadge(status: row.value.status)
                            }
                            .help(row.value.note ?? "")
                            .accessibilityElement(children: .combine)
                        }
                        Divider().gridCellUnsizedAxes(.horizontal)
                        GridRow {
                            Text("Lead for an effect").font(.headline)
                            Text(route.parametricLeadMs.map { LabFormat.ms($0, digits: 1) } ?? "—")
                                .font(.headline).monospacedDigit().gridColumnAlignment(.trailing)
                            Text(route.parametricLeadMs == nil
                                 ? "At least \(LabFormat.ms(route.knownParametricMs)) known"
                                 : "Submit this much before the sound")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                if let note = model.lastMeasurement {
                    Label(note, systemImage: "info.circle").font(.callout).foregroundStyle(.secondary)
                }
                HStack(spacing: LabSpacing.xs) {
                    Button("Measure Send Latency", systemImage: "timer") { measure() }
                        .disabled(!session.canOperate || session.simulated)
                        .help(session.simulated ? "Simulation has no real send path to measure"
                              : "Reads the haptics pump's send times; play an effect for a few seconds first")
                    Button("Reset", systemImage: "arrow.counterclockwise") { model.reset() }
                    Spacer(minLength: LabSpacing.xs)
                    Button("Export…", systemImage: "square.and.arrow.up") { export() }
                        .buttonStyle(.borderedProminent)
                        .help("Write a .tactiletiming file for a game (docs/Formats.md)")
                }
                Text("End-to-end and actuator values need a contact pickup on the grip and a microphone at the pad speaker; they are not measured by this version.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func measure() {
        guard let controller = session.selectedController, let metrics = controller.hapticsMetrics() else {
            session.showError(LabError.invalid("Start haptics on the controller first (play any effect), then measure."))
            return
        }
        model.recordSendLatency(metrics, model: session.selectedDevice?.model ?? "DualSense")
    }

    private func export() {
        do {
            if let url = try model.export() {
                session.sounds?.play(.exportComplete)
                session.note("Exported \(url.lastPathComponent).")
            }
        } catch { session.showError(error) }
    }
}

/// Where a timing value comes from, as text and symbol (never colour alone).
struct TimingStatusBadge: View {
    let status: TimingValue.Status
    var body: some View {
        Label(status.title, systemImage: status.symbol)
            .font(.caption)
            .foregroundStyle(status == .unmeasured ? .secondary : .primary)
            .padding(.horizontal, LabSpacing.xs).padding(.vertical, 2)
            .background(.fill.quaternary, in: .capsule)
    }
}
