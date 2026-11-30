import Foundation
import Testing
import Tactile
@testable import Tactile_Lab

@MainActor
@Suite struct AuthoringExportTests {
    @Test func triggerDesignerExportsBothSidesUnderStableIDs() throws {
        let left = TriggerDesign(spec: TriggerPreset.brakePedal.spec)
        let right = TriggerDesign(spec: TriggerPreset.weaponTrigger.spec)
        let doc = TriggerDocumentFiles.document(name: "Designer", left: left, right: right)
        #expect(doc.validate().isEmpty)
        #expect(try doc.effect(id: TriggerDocumentFiles.leftID) == TriggerPreset.brakePedal.effect)
        #expect(try doc.effect(id: TriggerDocumentFiles.rightID) == TriggerPreset.weaponTrigger.effect)
        #expect(doc.effects.map(\.side) == [.left, .right])
        // What a game reads back is what the designer shows.
        let back = try TriggerDocument(data: doc.encoded())
        let designs = TriggerDocumentFiles.designs(from: back)
        #expect(try designs.left?.effect() == TriggerPreset.brakePedal.effect)
        #expect(try designs.right?.effect() == TriggerPreset.weaponTrigger.effect)
    }

    @Test func importFallsBackToSidesThenOrder() {
        let bySide = TriggerDocument(effects: [
            TriggerDocumentEntry(id: "a", side: .right, spec: TriggerPreset.gallop.spec),
            TriggerDocumentEntry(id: "b", side: .left, spec: TriggerPreset.bowDraw.spec),
        ])
        let d1 = TriggerDocumentFiles.designs(from: bySide)
        #expect(d1.left?.spec == TriggerDesign(spec: TriggerPreset.bowDraw.spec).spec)
        #expect(d1.right?.spec == TriggerDesign(spec: TriggerPreset.gallop.spec).spec)
        let single = TriggerDocument(effects: [TriggerDocumentEntry(id: "only", spec: TriggerPreset.clickDetent.spec)])
        let d2 = TriggerDocumentFiles.designs(from: single)
        #expect(d2.left != nil && d2.right == nil)
    }

    @Test func timingProfileStartsUnmeasuredAndRecordsSendLatency() {
        let model = TimingProfileModel(library: "test")
        #expect(model.rows.count == 9)
        #expect(model.route?.hostSendMs.status == .unmeasured)
        var metrics = HapticsMetrics()
        metrics.reportsSent = 10
        metrics.sendLatencyMeanUs = 1500
        #expect(!model.recordSendLatency(metrics, model: "DualSense"))  // too few reports
        #expect(model.lastMeasurement != nil)
        metrics.reportsSent = 600
        metrics.sendLatencyP99Us = 4200
        #expect(model.recordSendLatency(metrics, model: "DualSense"))
        let host = model.profile.route(.bluetooth)!.hostSendMs
        #expect(host.status == .measured && host.value == 1.5 && host.p99 == 4.2 && host.samples == 600)
        #expect(model.profile.controller?.model == "DualSense")
        #expect(model.route?.parametricLeadMs == nil)  // link and actuator still unmeasured
        model.reset()
        #expect(model.profile.route(.bluetooth)!.hostSendMs.status == .unmeasured)
    }
}
