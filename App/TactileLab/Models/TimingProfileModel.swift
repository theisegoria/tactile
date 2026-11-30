import AppKit
import Observation
import Tactile

/// The timing profile the Lab exports (`.tactiletiming`, docs/Formats.md).
/// It starts with the protocol and buffering values the library knows; the
/// host send latency is measured from the haptics pump of a connected
/// controller. End-to-end and actuator values need a contact pickup and stay
/// unmeasured until the owner runs that measurement.
@MainActor @Observable final class TimingProfileModel {
    static let shared = TimingProfileModel()

    private(set) var profile: HapticsTimingProfile
    var transport: TimingRoute.Transport = .bluetooth
    private(set) var lastMeasurement: String?

    init(library: String = TactileVersion.string) {
        profile = .unmeasured(library: library)
    }

    var route: TimingRoute? { profile.route(transport) }

    /// One labelled row per part of the route, in path order.
    var rows: [(label: String, value: TimingValue)] {
        guard let r = route else { return [] }
        return [("Report period", r.reportPeriodMs), ("Wait for a report slot", r.slotWaitMs),
                ("Jitter buffer (streamed PCM)", r.jitterBufferMs), ("Resampler delay (streamed PCM)", r.resamplerDelayMs),
                ("Host send", r.hostSendMs), ("Radio or bus link", r.linkMs), ("Actuator onset", r.actuatorOnsetMs),
                ("End to end, effect", r.endToEndMs), ("End to end, speaker", r.speakerEndToEndMs)]
    }

    /// Records the pump's send latency as the Bluetooth route's host send
    /// time. Needs at least 50 sent reports; returns false otherwise.
    @discardableResult
    func recordSendLatency(_ metrics: HapticsMetrics, model: String, firmware: String? = nil) -> Bool {
        guard metrics.reportsSent >= 50, metrics.sendLatencyMeanUs.isFinite, metrics.sendLatencyMeanUs > 0 else {
            lastMeasurement = "Not enough reports sent yet (\(metrics.reportsSent) of 50). Play an effect for a few seconds first."
            return false
        }
        guard let index = profile.routes.firstIndex(where: { $0.transport == .bluetooth }) else { return false }
        profile.routes[index].hostSendMs = .measured(metrics.sendLatencyMeanUs / 1000, samples: metrics.reportsSent,
                                                     p99: metrics.sendLatencyP99Us / 1000,
                                                     note: "haptics pump: report built → set-report returned")
        profile.controller = .init(model: model, firmware: firmware)
        profile.createdAt = Date().formatted(.iso8601)
        lastMeasurement = "Measured over \(metrics.reportsSent) reports."
        return true
    }

    /// Back to the unmeasured profile.
    func reset() {
        profile = .unmeasured(library: profile.library)
        lastMeasurement = nil
    }

    /// Asks where to save and writes the profile. Returns the URL, or nil when cancelled.
    func export() throws -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.tactileTiming]
        panel.nameFieldStringValue = "Haptics timing.\(HapticsTimingProfile.fileExtension)"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        try profile.write(to: url)
        return url
    }
}

extension TimingValue.Status {
    var title: String {
        switch self {
        case .unmeasured: "Unmeasured"
        case .specified: "Specified"
        case .computed: "Computed"
        case .measured: "Measured"
        }
    }

    var symbol: String {
        switch self {
        case .unmeasured: "questionmark.circle"
        case .specified: "doc.text"
        case .computed: "function"
        case .measured: "checkmark.seal"
        }
    }
}
