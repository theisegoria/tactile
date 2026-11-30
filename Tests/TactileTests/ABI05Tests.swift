import Foundation
import Testing
import TactileCore
@testable import Tactile
@testable import TactileCABI
import CTactileHeaders

private let documentJSON = #"""
{"format":"tactile.trigger","schemaVersion":1,"name":"abi","effects":[
 {"id":"pistol","side":"right","effect":{"type":"weapon","start":2,"end":6,"strength":8}},
 {"id":"brake","effect":{"type":"slopeFeedback","startPosition":0,"endPosition":9,"startStrength":1,"endStrength":8}},
 {"id":"bad","effect":{"type":"weapon","start":8,"end":2,"strength":9}}
]}
"""#

private func bytes(_ e: tactile_trigger_effect) -> [UInt8] { withUnsafeBytes(of: e.bytes) { Array($0) } }

@Suite struct ABI05Tests {
    @Test func versionIsAdditive() {
        #expect(TACTILE_ABI_VERSION_MAJOR == 0 && TACTILE_ABI_VERSION_MINOR == 5)
        #expect(TactileCABI.tactile_abi_version() == 0x0000_0005)
    }

    @Test func triggerFromDocumentResolvesIDsAndSides() {
        var e = tactile_trigger_effect()
        var side: Int32 = 99
        #expect(TactileCABI.tactile_trigger_from_document(documentJSON, 0, "pistol", &e, &side) == TACTILE_OK.rawValue)
        #expect(bytes(e) == TriggerPreset.weaponTrigger.effect.bytes)
        #expect(side == Int32(TACTILE_TRIGGER_RIGHT.rawValue))
        #expect(TactileCABI.tactile_trigger_from_document(documentJSON, 0, "brake", &e, &side) == TACTILE_OK.rawValue)
        #expect(bytes(e) == TriggerPreset.brakePedal.effect.bytes)
        #expect(side == -1)
        // NULL id = first entry; NULL side is allowed.
        #expect(TactileCABI.tactile_trigger_from_document(documentJSON, 0, nil, &e, nil) == TACTILE_OK.rawValue)
        #expect(bytes(e) == TriggerPreset.weaponTrigger.effect.bytes)
        // Explicit length (no NUL needed).
        let utf8 = Array(documentJSON.utf8)
        utf8.withUnsafeBufferPointer { p in
            p.withMemoryRebound(to: CChar.self) { c in
                #expect(TactileCABI.tactile_trigger_from_document(c.baseAddress, c.count, "pistol", &e, nil) == TACTILE_OK.rawValue)
            }
        }
    }

    @Test func triggerFromDocumentErrors() {
        var e = tactile_trigger_effect()
        let before = bytes(e)
        #expect(TactileCABI.tactile_trigger_from_document(documentJSON, 0, "missing", &e, nil) == TACTILE_ERR_NOT_FOUND.rawValue)
        #expect(TactileCABI.tactile_trigger_from_document(documentJSON, 0, "bad", &e, nil) == TACTILE_ERR_INVALID_ARGUMENT.rawValue)
        #expect(bytes(e) == before)  // untouched on failure
        #expect(TactileCABI.tactile_trigger_from_document(#"{"schemaVersion":3}"#, 0, nil, &e, nil) == TACTILE_ERR_VERSION.rawValue)
        #expect(TactileCABI.tactile_trigger_from_document("{", 0, nil, &e, nil) == TACTILE_ERR_INVALID_ARGUMENT.rawValue)
        #expect(TactileCABI.tactile_trigger_from_document(nil, 0, nil, &e, nil) == TACTILE_ERR_INVALID_ARGUMENT.rawValue)
        #expect(TactileCABI.tactile_trigger_from_document(documentJSON, 0, nil, nil, nil) == TACTILE_ERR_INVALID_ARGUMENT.rawValue)
        #expect(TactileCABI.tactile_trigger_from_document_file("/nonexistent/x.tactiletrigger", nil, &e, nil) == TACTILE_ERR_NOT_FOUND.rawValue)
    }

    @Test func triggerFromDocumentFileReadsWhatSwiftWrites() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("abi05-\(UUID().uuidString).tactiletrigger")
        defer { try? FileManager.default.removeItem(at: url) }
        let doc = TriggerDocument(name: "t", effects: [TriggerDocumentEntry(id: "bow", side: .left, spec: TriggerPreset.bowDraw.spec)])
        try doc.write(to: url)
        var e = tactile_trigger_effect()
        var side: Int32 = 99
        #expect(TactileCABI.tactile_trigger_from_document_file(url.path, "bow", &e, &side) == TACTILE_OK.rawValue)
        #expect(bytes(e) == TriggerPreset.bowDraw.effect.bytes)
        #expect(side == Int32(TACTILE_TRIGGER_LEFT.rawValue))
    }
}
