// The content formats a game loads (docs/Formats.md): round trips, stable
// encoding, version and format checks, and golden sample files in
// Samples/Formats (regenerate with TACTILE_REGENERATE_SAMPLES=1 after an
// intentional format change, and review the diff).

import Foundation
import Testing
import TactileCore
@testable import TactileHaptics

private let samplesDir = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Samples/Formats")

private func golden(_ name: String, _ data: Data) throws {
    let url = samplesDir.appendingPathComponent(name)
    if ProcessInfo.processInfo.environment["TACTILE_REGENERATE_SAMPLES"] == "1" {
        try FileManager.default.createDirectory(at: samplesDir, withIntermediateDirectories: true)
        try data.write(to: url)
    }
    let stored = try Data(contentsOf: url)
    #expect(stored == data, "\(name) differs from the library's encoding; regenerate deliberately if the format changed")
}

/// The example trigger library shipped in Samples/Formats.
let exampleTriggers = TriggerDocument(name: "Example weapons", effects: [
    TriggerDocumentEntry(id: "pistol", name: "Pistol", side: .right, spec: .weapon(start: 2, end: 6, strength: 8),
                         notes: "Breaks a third of the way down."),
    TriggerDocumentEntry(id: "bow", name: "Bow draw", side: .left, spec: .bow(start: 1, end: 6, strength: 6, snapForce: 8)),
    TriggerDocumentEntry(id: "brake", name: "Brake pedal", spec: .slopeFeedback(startPosition: 0, endPosition: 9,
                                                                                 startStrength: 1, endStrength: 8)),
    TriggerDocumentEntry(id: "smg", name: "SMG", side: .right,
                         spec: .machine(start: 1, end: 9, amplitudeA: 7, amplitudeB: 3, frequency: 9, period: 2)),
])

@Suite struct TriggerDocumentTests {
    @Test func roundTripsAndEncodesStably() throws {
        let data = try exampleTriggers.encoded()
        let back = try TriggerDocument(data: data)
        #expect(back == exampleTriggers)
        #expect(try back.encoded() == data)  // byte-identical re-save
        try golden("example.tactiletrigger", data)
    }

    @Test func writesDerivedBytesAndCurveForOtherReaders() throws {
        let json = try JSONSerialization.jsonObject(with: exampleTriggers.encoded()) as! [String: Any]
        #expect(json["format"] as? String == "tactile.trigger")
        #expect(json["schemaVersion"] as? Int == 1)
        let first = (json["effects"] as! [[String: Any]])[0]
        #expect(first["bytes"] as? [Int] == TriggerPreset.weaponTrigger.effect.bytes.map(Int.init))
        let curve = first["curve"] as! [String: Any]
        #expect((curve["zoneResistance"] as! [Double]).count == 10)
        #expect(curve["releasePosition"] as? Double == 0.6)
    }

    @Test func entryWithOnlyBytesDecodesFromBytes() throws {
        let bytes = TriggerPreset.clickDetent.effect.bytes.map(String.init).joined(separator: ",")
        let doc = try TriggerDocument(data: Data(#"{"schemaVersion":1,"effects":[{"id":"x","bytes":[\#(bytes)]}]}"#.utf8))
        #expect(try doc.effect(id: "x") == TriggerPreset.clickDetent.effect)
        #expect(doc.name == "Untitled" && doc.effects[0].name == "x" && doc.effects[0].side == nil)
    }

    @Test func rejectsNewerSchemaAndOtherFormats() {
        #expect(throws: TriggerDocument.Failure.unsupportedSchemaVersion(2)) {
            try TriggerDocument(data: Data(#"{"schemaVersion":2,"effects":[]}"#.utf8))
        }
        #expect(throws: TriggerDocument.Failure.wrongFormat("tactile.timing")) {
            try TriggerDocument(data: Data(#"{"format":"tactile.timing","schemaVersion":1}"#.utf8))
        }
        #expect(throws: (any Error).self) {  // an entry needs effect or bytes
            try TriggerDocument(data: Data(#"{"schemaVersion":1,"effects":[{"id":"x"}]}"#.utf8))
        }
    }

    @Test func lookupAndValidation() throws {
        #expect(try exampleTriggers.effect() == TriggerPreset.weaponTrigger.effect)  // nil id = first
        #expect(try exampleTriggers.effect(id: "bow") == TriggerPreset.bowDraw.effect)
        #expect(throws: TriggerDocument.Failure.notFound("nope")) { try exampleTriggers.effect(id: "nope") }
        var bad = exampleTriggers
        bad.effects.append(TriggerDocumentEntry(id: "pistol", spec: .weapon(start: 7, end: 3, strength: 9)))
        let problems = bad.validate()
        #expect(problems.contains(.duplicateID("pistol")))
        #expect(problems.contains { if case .invalidEffect = $0 { true } else { false } })
        #expect(exampleTriggers.validate().isEmpty)
    }
}

@Suite struct TimingProfileTests {
    static let fixed = HapticsTimingProfile.unmeasured(library: "0.5.0", createdAt: "2026-12-01T00:00:00Z")

    @Test func defaultProfileHasOnlyProtocolAndBufferValues() throws {
        let bt = try #require(Self.fixed.route(.bluetooth))
        #expect(bt.reportPeriodMs.status == .specified)
        #expect(abs(bt.reportPeriodMs.value! - 10.6667) < 0.001)
        #expect(bt.slotWaitMs.status == .computed)
        #expect(abs(bt.jitterBufferMs.value! - 21.333) < 0.01)
        // Same delay the resampler reports for 48 kHz input.
        let r = StreamingResampler(inputRate: 48_000)
        #expect(abs(bt.resamplerDelayMs.value! - r.latencyOutputSamples / 3) < 0.001)
        for v in [bt.hostSendMs, bt.linkMs, bt.actuatorOnsetMs, bt.endToEndMs, bt.speakerEndToEndMs] {
            #expect(v.status == .unmeasured && v.value == nil)
        }
        #expect(bt.parametricLeadMs == nil && bt.streamedLeadMs == nil)
        #expect(abs(bt.knownParametricMs - bt.slotWaitMs.value!) < 1e-9)
        let usb = try #require(Self.fixed.route(.usb))
        #expect(usb.reportPeriodMs.status == .unmeasured)
        #expect(Self.fixed.actuators.count == 2)
        #expect(Self.fixed.actuators.allSatisfy { $0.resonanceHz.status == .unmeasured && $0.response.allSatisfy { $0.relativeDB.value == nil } })
    }

    @Test func leadIsKnownOnceEveryPartIsMeasured() {
        var bt = TimingRoute.bluetooth()
        bt.hostSendMs = .measured(1.5, samples: 900, p99: 3)
        bt.linkMs = .measured(6, samples: 50)
        #expect(bt.parametricLeadMs == nil)
        bt.actuatorOnsetMs = .measured(4, samples: 50)
        let lead = bt.parametricLeadMs!
        #expect(abs(lead - (10.6667 / 2 + 1.5 + 6 + 4)) < 0.001)
        #expect(abs(bt.streamedLeadMs! - (lead + bt.jitterBufferMs.value! + bt.resamplerDelayMs.value!)) < 1e-9)
        bt.endToEndMs = .measured(14, samples: 50)  // a direct measurement wins over the sum
        #expect(bt.parametricLeadMs == 14)
    }

    @Test func unmeasuredValuesCannotCarryNumbers() {
        #expect(TimingValue(value: 3, status: .unmeasured).value == nil)
        #expect(TimingValue(value: nil, status: .measured).status == .unmeasured)
    }

    @Test func roundTripsAndEncodesStably() throws {
        let data = try Self.fixed.encoded()
        let back = try HapticsTimingProfile(data: data)
        #expect(back == Self.fixed)
        #expect(try back.encoded() == data)
        try golden("example.tactiletiming", data)
        #expect(throws: HapticsTimingProfile.Failure.unsupportedSchemaVersion(9)) {
            try HapticsTimingProfile(data: Data(#"{"schemaVersion":9}"#.utf8))
        }
    }
}

@Suite struct PatternFormatTests {
    /// An example covering every event type (no audio clip, so it loads anywhere).
    static let example = HapticPattern(name: "Example reload", tracks: [
        HapticPatternTrack(id: "fx", name: "Effects", events: [
            HapticPatternEvent(id: "e1", time: 0, .effect(.click(intensity: 0.8, frequency: 230), side: .right)),
            HapticPatternEvent(id: "e2", time: 0.12, .effect(.impact(intensity: 0.9), side: .both)),
            HapticPatternEvent(id: "e3", time: 0.3, .effect(.texture(intensity: 0.4, grainRate: 50, duration: 0.25), side: .left)),
        ]),
        HapticPatternTrack(id: "motors", name: "Rumble", events: [
            HapticPatternEvent(id: "r1", time: 0.12, .rumble(Rumble(left: 160, right: 40), duration: 0.1)),
        ]),
        HapticPatternTrack(id: "triggers", name: "Triggers", events: [
            HapticPatternEvent(id: "t1", time: 0, .trigger(.right, .weapon(start: 2, end: 6, strength: 8))),
            HapticPatternEvent(id: "t2", time: 0.55, .trigger(.right, .off)),
        ]),
        HapticPatternTrack(id: "light", name: "Lightbar", events: [
            HapticPatternEvent(id: "l1", time: 0, .lightbar(LightbarColor(red: 255, green: 96, blue: 0), interpolation: .step)),
            HapticPatternEvent(id: "l2", time: 0.55, .lightbar(LightbarColor(red: 0, green: 0, blue: 40), interpolation: .linear)),
        ]),
    ])

    @Test func roundTripsAndEncodesStably() throws {
        let data = try Self.example.encoded()
        let back = try HapticPattern(data: data)
        #expect(back == Self.example)
        #expect(try back.encoded() == data)
        try golden("example.tactilepattern", data)
        let preview = try HapticPatternRenderer.renderOffline(back)
        #expect(preview.frameCount > 0 && preview.left.contains { $0 != 0 })
    }
}
