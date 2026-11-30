// Haptics timing and actuator profile: what a game needs to schedule haptics
// against its audio, per route (Bluetooth report 0x32, USB audio), plus the
// actuators' response. Stored as `.tactiletiming` JSON; specified in
// docs/Formats.md.
//
// Every number carries a status. `specified` and `computed` values follow
// from the protocol and the library's own buffering; `measured` values come
// from a run on real hardware (Tactile Lab's timing tools); everything else is
// `unmeasured` with a null value. Nothing in a default profile is measured.

/// A number with provenance.
public struct TimingValue: Sendable, Hashable, Codable {
    public enum Status: String, Sendable, Hashable, Codable, CaseIterable {
        /// Not measured yet: `value` is nil.
        case unmeasured
        /// Fixed by the protocol (e.g. the 0x32 report period).
        case specified
        /// Follows from the library's configuration (buffers, filters).
        case computed
        /// Measured on hardware; `samples` and `p99` describe the run.
        case measured
    }

    public var value: Double?
    public var status: Status
    /// Number of observations behind a measured value.
    public var samples: Int?
    /// 99th percentile of a measured value, same unit.
    public var p99: Double?
    /// How it was obtained or why it is missing.
    public var note: String?

    public init(value: Double?, status: Status, samples: Int? = nil, p99: Double? = nil, note: String? = nil) {
        self.value = status == .unmeasured ? nil : value
        self.status = value == nil ? .unmeasured : status
        self.samples = samples
        self.p99 = p99
        self.note = note
    }

    public static func unmeasured(_ note: String? = nil) -> TimingValue { TimingValue(value: nil, status: .unmeasured, note: note) }
    public static func specified(_ v: Double, _ note: String? = nil) -> TimingValue { TimingValue(value: v, status: .specified, note: note) }
    public static func computed(_ v: Double, _ note: String? = nil) -> TimingValue { TimingValue(value: v, status: .computed, note: note) }
    public static func measured(_ v: Double, samples: Int, p99: Double? = nil, note: String? = nil) -> TimingValue {
        TimingValue(value: v, status: .measured, samples: samples, p99: p99, note: note)
    }

    public var isKnown: Bool { value != nil }
}

/// A `.tactiletiming` document.
public struct HapticsTimingProfile: Sendable, Hashable, Codable {
    public static let fileExtension = "tactiletiming"
    public static let typeIdentifier = "com.tactile.timing"
    public static let formatName = "tactile.timing"
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    /// When the profile was written, ISO 8601 (e.g. "2026-12-01T09:30:00Z").
    public var createdAt: String
    /// Library version that wrote it (e.g. "0.5.0").
    public var library: String
    /// Controller the measured values came from (nil when nothing is measured).
    public var controller: ControllerDescription?
    public var routes: [TimingRoute]
    public var actuators: [ActuatorProfile]

    public struct ControllerDescription: Sendable, Hashable, Codable {
        /// "DualSense" or "DualSense Edge".
        public var model: String
        public var firmware: String?
        public init(model: String, firmware: String? = nil) {
            self.model = model
            self.firmware = firmware
        }
    }

    public init(createdAt: String, library: String, controller: ControllerDescription? = nil,
                routes: [TimingRoute], actuators: [ActuatorProfile]) {
        schemaVersion = Self.currentSchemaVersion
        self.createdAt = createdAt
        self.library = library
        self.controller = controller
        self.routes = routes
        self.actuators = actuators
    }

    /// The profile before any measurement: the protocol and buffering values
    /// filled in, every hardware value unmeasured.
    /// - Parameters:
    ///   - sourceSampleRate: rate of the audio a game streams into haptics
    ///     (sets the resampler delay); 48 kHz by default.
    ///   - jitterBufferFrames: the mixer's prefill (`HapticsMixer.streamPrefillFrames`).
    public static func unmeasured(library: String, sourceSampleRate: Double = 48_000,
                                  jitterBufferFrames: Int = 64, createdAt: String) -> HapticsTimingProfile {
        HapticsTimingProfile(createdAt: createdAt, library: library, controller: nil,
                             routes: [.bluetooth(sourceSampleRate: sourceSampleRate, jitterBufferFrames: jitterBufferFrames), .usb()],
                             actuators: [.unmeasured(.left), .unmeasured(.right)])
    }

    public enum Failure: Error, Sendable, Equatable {
        case unsupportedSchemaVersion(Int)
        case wrongFormat(String)
    }

    /// The route for `transport`, if present.
    public func route(_ transport: TimingRoute.Transport) -> TimingRoute? { routes.first { $0.transport == transport } }

    // File helpers live in TactileHaptics (`ContentFiles.swift`).

    private enum CodingKeys: String, CodingKey { case format, schemaVersion, createdAt, library, controller, routes, actuators }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let f = try c.decodeIfPresent(String.self, forKey: .format), f != Self.formatName { throw Failure.wrongFormat(f) }
        let v = try c.decode(Int.self, forKey: .schemaVersion)
        guard v <= Self.currentSchemaVersion else { throw Failure.unsupportedSchemaVersion(v) }
        schemaVersion = v
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
        library = try c.decodeIfPresent(String.self, forKey: .library) ?? ""
        controller = try c.decodeIfPresent(ControllerDescription.self, forKey: .controller)
        routes = try c.decodeIfPresent([TimingRoute].self, forKey: .routes) ?? []
        actuators = try c.decodeIfPresent([ActuatorProfile].self, forKey: .actuators) ?? []
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(Self.formatName, forKey: .format)
        try c.encode(schemaVersion, forKey: .schemaVersion)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encode(library, forKey: .library)
        try c.encodeIfPresent(controller, forKey: .controller)
        try c.encode(routes, forKey: .routes)
        try c.encode(actuators, forKey: .actuators)
    }
}

/// Latency of one haptics route, from the game handing haptics to the
/// library until the actuator moves. All values in milliseconds.
public struct TimingRoute: Sendable, Hashable, Codable {
    public enum Transport: String, Sendable, Hashable, Codable, CaseIterable { case bluetooth, usb }

    public var transport: Transport
    /// How haptics travel on this route.
    public var path: String
    /// Interval between haptics packets (0x32 over Bluetooth).
    public var reportPeriodMs: TimingValue
    /// Mean wait for the next packet slot (half the period).
    public var slotWaitMs: TimingValue
    /// The mixer's jitter buffer for streamed PCM (0 for parametric effects).
    public var jitterBufferMs: TimingValue
    /// Group delay of the resampler for streamed PCM at the profile's source rate.
    public var resamplerDelayMs: TimingValue
    /// From building a packet to the host's send call returning.
    public var hostSendMs: TimingValue
    /// Radio or bus transit plus the controller's own buffering.
    public var linkMs: TimingValue
    /// From the controller receiving samples to the actuator moving.
    public var actuatorOnsetMs: TimingValue
    /// Whole path for a parametric effect, measured with a contact pickup.
    public var endToEndMs: TimingValue
    /// Whole path for the pad speaker (0x36), measured with a microphone.
    public var speakerEndToEndMs: TimingValue

    public init(transport: Transport, path: String, reportPeriodMs: TimingValue, slotWaitMs: TimingValue,
                jitterBufferMs: TimingValue, resamplerDelayMs: TimingValue, hostSendMs: TimingValue = .unmeasured(),
                linkMs: TimingValue = .unmeasured(), actuatorOnsetMs: TimingValue = .unmeasured(),
                endToEndMs: TimingValue = .unmeasured(), speakerEndToEndMs: TimingValue = .unmeasured()) {
        self.transport = transport
        self.path = path
        self.reportPeriodMs = reportPeriodMs
        self.slotWaitMs = slotWaitMs
        self.jitterBufferMs = jitterBufferMs
        self.resamplerDelayMs = resamplerDelayMs
        self.hostSendMs = hostSendMs
        self.linkMs = linkMs
        self.actuatorOnsetMs = actuatorOnsetMs
        self.endToEndMs = endToEndMs
        self.speakerEndToEndMs = speakerEndToEndMs
    }

    /// Bluetooth report 0x32 at 3 kHz: period and buffering filled in.
    public static func bluetooth(sourceSampleRate: Double = 48_000, jitterBufferFrames: Int = 64) -> TimingRoute {
        let period = HapticsFormat.reportPeriodSeconds * 1000
        let rate = sourceSampleRate.isFinite && sourceSampleRate > 0 ? sourceSampleRate : 48_000
        // Same radius as StreamingResampler: 12 zero crossings at 0.45 × the lower Nyquist.
        let cutoff = 0.45 * min(1, HapticsFormat.sampleRate / rate)
        let radius = (12 / (2 * cutoff)).rounded(.up)
        let resampler = radius / rate * 1000
        return TimingRoute(
            transport: .bluetooth, path: "report 0x32: 3 kHz stereo, 8-bit, 32 frames per report",
            reportPeriodMs: .specified(period, "32 frames at 3 kHz"),
            slotWaitMs: .computed(period / 2, "mean wait for the next report slot"),
            jitterBufferMs: .computed(Double(max(0, jitterBufferFrames)) / HapticsFormat.sampleRate * 1000,
                                      "streamed PCM only; parametric effects skip it"),
            resamplerDelayMs: .computed(resampler, "streamed PCM at \(Int(rate.rounded())) Hz"),
            hostSendMs: .unmeasured("Tactile Lab › Diagnostics › Timing, with a controller connected"),
            linkMs: .unmeasured("needs a capture of the radio link"),
            actuatorOnsetMs: .unmeasured("needs a contact pickup on the grip"),
            endToEndMs: .unmeasured("needs a contact pickup on the grip"),
            speakerEndToEndMs: .unmeasured("needs a microphone at the pad speaker"))
    }

    /// USB: the pad's own audio interface carries haptics (channels 3–4);
    /// the host's audio output, not the library's pump, sets the timing.
    public static func usb() -> TimingRoute {
        TimingRoute(
            transport: .usb, path: "USB audio interface, channels 3 and 4 (host audio output)",
            reportPeriodMs: .unmeasured("set by the host audio buffer, not by report 0x32"),
            slotWaitMs: .unmeasured("set by the host audio buffer"),
            jitterBufferMs: .unmeasured("set by the host audio buffer"),
            resamplerDelayMs: .unmeasured("depends on the host audio graph"),
            hostSendMs: .unmeasured(), linkMs: .unmeasured(), actuatorOnsetMs: .unmeasured("needs a contact pickup on the grip"),
            endToEndMs: .unmeasured("needs a contact pickup on the grip"),
            speakerEndToEndMs: .unmeasured("needs a microphone at the pad speaker"))
    }

    /// The parts that add up to the haptic path for a parametric effect, in order.
    public var parametricParts: [TimingValue] { [slotWaitMs, hostSendMs, linkMs, actuatorOnsetMs] }

    /// How far ahead of its audio a game should submit a parametric effect so
    /// both land together, before subtracting the game's own audio output
    /// latency: the measured end-to-end value when there is one, else the sum
    /// of the parts once every part is known; nil while anything is unmeasured.
    public var parametricLeadMs: Double? {
        if let e = endToEndMs.value { return e }
        let parts = parametricParts
        guard parts.allSatisfy(\.isKnown) else { return nil }
        return parts.reduce(0) { $0 + ($1.value ?? 0) }
    }

    /// The same for streamed PCM (adds the jitter buffer and resampler delay).
    public var streamedLeadMs: Double? {
        guard let p = parametricLeadMs, let j = jitterBufferMs.value, let r = resamplerDelayMs.value else { return nil }
        return p + j + r
    }

    /// The known lower bound of the parametric lead (sum of the known parts).
    public var knownParametricMs: Double { parametricParts.compactMap(\.value).reduce(0, +) }

    private enum CodingKeys: String, CodingKey {
        case transport, path, reportPeriodMs, slotWaitMs, jitterBufferMs, resamplerDelayMs, hostSendMs, linkMs,
             actuatorOnsetMs, endToEndMs, speakerEndToEndMs, parametricLeadMs, streamedLeadMs, knownParametricMs
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v(_ k: CodingKeys) throws -> TimingValue { try c.decodeIfPresent(TimingValue.self, forKey: k) ?? .unmeasured() }
        transport = try c.decode(Transport.self, forKey: .transport)
        path = try c.decodeIfPresent(String.self, forKey: .path) ?? ""
        reportPeriodMs = try v(.reportPeriodMs)
        slotWaitMs = try v(.slotWaitMs)
        jitterBufferMs = try v(.jitterBufferMs)
        resamplerDelayMs = try v(.resamplerDelayMs)
        hostSendMs = try v(.hostSendMs)
        linkMs = try v(.linkMs)
        actuatorOnsetMs = try v(.actuatorOnsetMs)
        endToEndMs = try v(.endToEndMs)
        speakerEndToEndMs = try v(.speakerEndToEndMs)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(transport, forKey: .transport)
        try c.encode(path, forKey: .path)
        try c.encode(reportPeriodMs, forKey: .reportPeriodMs)
        try c.encode(slotWaitMs, forKey: .slotWaitMs)
        try c.encode(jitterBufferMs, forKey: .jitterBufferMs)
        try c.encode(resamplerDelayMs, forKey: .resamplerDelayMs)
        try c.encode(hostSendMs, forKey: .hostSendMs)
        try c.encode(linkMs, forKey: .linkMs)
        try c.encode(actuatorOnsetMs, forKey: .actuatorOnsetMs)
        try c.encode(endToEndMs, forKey: .endToEndMs)
        try c.encode(speakerEndToEndMs, forKey: .speakerEndToEndMs)
        // Derived, for readers; ignored when reading. Null while incomplete.
        try c.encode(parametricLeadMs, forKey: .parametricLeadMs)
        try c.encode(streamedLeadMs, forKey: .streamedLeadMs)
        try c.encode((knownParametricMs * 1000).rounded() / 1000, forKey: .knownParametricMs)
    }
}

/// Response of one voice-coil actuator.
public struct ActuatorProfile: Sendable, Hashable, Codable {
    public enum Side: String, Sendable, Hashable, Codable { case left, right }

    /// One point of the frequency response, relative to the strongest point.
    public struct ResponsePoint: Sendable, Hashable, Codable {
        public var frequencyHz: Double
        public var relativeDB: TimingValue
        public init(frequencyHz: Double, relativeDB: TimingValue) {
            self.frequencyHz = frequencyHz
            self.relativeDB = relativeDB
        }
    }

    public var side: Side
    /// Frequency of the strongest response, Hz.
    public var resonanceHz: TimingValue
    /// 10–90 % rise of a step at resonance, ms.
    public var riseTimeMs: TimingValue
    /// 90–10 % decay after the drive stops, ms.
    public var decayTimeMs: TimingValue
    /// Response at the sweep frequencies (dB relative to the peak).
    public var response: [ResponsePoint]

    public init(side: Side, resonanceHz: TimingValue, riseTimeMs: TimingValue, decayTimeMs: TimingValue, response: [ResponsePoint]) {
        self.side = side
        self.resonanceHz = resonanceHz
        self.riseTimeMs = riseTimeMs
        self.decayTimeMs = decayTimeMs
        self.response = response
    }

    /// Frequencies the actuator sweep measures (voice coils respond roughly 50–400 Hz).
    public static let sweepFrequencies: [Double] = [40, 55, 70, 90, 110, 140, 170, 200, 250, 320, 400, 500]

    public static func unmeasured(_ side: Side) -> ActuatorProfile {
        let note = "needs a contact pickup on the grip"
        return ActuatorProfile(side: side, resonanceHz: .unmeasured(note), riseTimeMs: .unmeasured(note),
                               decayTimeMs: .unmeasured(note),
                               response: sweepFrequencies.map { ResponsePoint(frequencyHz: $0, relativeDB: .unmeasured()) })
    }
}
