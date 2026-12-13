// The capture bundle: manifest fields, hashes and the rules an importer applies.

import Foundation
import Testing
import CryptoKit
@testable import CompanionFormat

private struct Studio: Codable, Equatable {
    var controller: String
}

@Suite struct CaptureBundleTests {
    private func manifest(version: Int = 1, format: String = "test.capture") -> CaptureManifest {
        CaptureManifest(format: format, formatVersion: version,
                        captureId: UUID(uuidString: "00000000-0000-4000-8000-000000000001") ?? UUID(),
                        createdAt: Date(timeIntervalSince1970: 1_800_000_000),
                        app: .init(name: "Haptic Preview", version: "0.1.0", build: "1"),
                        device: .init(model: "iPhone17,1", systemVersion: "27.0.0", capabilities: ["dualsense"]),
                        clock: .init(source: "ProcessInfo.systemUptime", unit: "s"), files: [], notes: "typed by the owner")
    }

    private func scratch() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("companion-format-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func write(_ manifest: CaptureManifest, in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent("capture.bundle")
        try CaptureBundle.write(manifest: manifest, studio: Studio(controller: "DualSense"), payloads: [
            .init(path: "ratings.json", role: "ratings", data: Data("[]".utf8)),
            .init(path: "sweeps/sweep-01.json", role: "trigger-sweep", data: Data("{\"samples\":[]}".utf8)),
        ], to: url)
        return url
    }

    @Test func hashesAreLowercaseHexSHA256() {
        let data = Data("abc".utf8)
        #expect(CompanionHash.sha256Hex(data) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        #expect(CompanionHash.sha256Hex(Data()) == SHA256.hash(data: Data()).map { String(format: "%02x", $0) }.joined())
    }

    @Test func writesEveryManifestFieldAndReadsItBack() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try write(manifest(), in: folder)
        let json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url.appendingPathComponent("manifest.json")))
            as? [String: Any])
        #expect(Set(json.keys) == ["format", "formatVersion", "captureId", "createdAt", "app", "device", "clock", "files", "notes", "studio"])
        #expect(json["createdAt"] as? String == "2027-01-15T08:00:00Z")
        #expect((json["device"] as? [String: Any])?["model"] as? String == "iPhone17,1")
        let files = try #require(json["files"] as? [[String: Any]])
        #expect(files.map { $0["path"] as? String } == ["ratings.json", "sweeps/sweep-01.json"])
        #expect(files[0]["sha256"] as? String == CompanionHash.sha256Hex(Data("[]".utf8)) && files[0]["bytes"] as? Int == 2)

        let read = try CaptureBundle.validate(at: url, format: "test.capture", maximumVersion: 1)
        #expect(read.captureId == manifest().captureId && read.createdAt == manifest().createdAt && read.files.count == 2)
        #expect(try CaptureBundle.studio(Studio.self, at: url) == Studio(controller: "DualSense"))
        // Nothing is left beside the bundle.
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["capture.bundle"])
    }

    @Test func aChangedFileRejectsTheWholeBundle() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try write(manifest(), in: folder)
        try Data("[ ]".utf8).write(to: url.appendingPathComponent("ratings.json"))
        #expect(throws: CaptureBundleError.sizeMismatch(path: "ratings.json", expected: 2, found: 3)) {
            try CaptureBundle.validate(at: url, format: "test.capture", maximumVersion: 1)
        }
        try Data("{}".utf8).write(to: url.appendingPathComponent("ratings.json"))
        #expect(throws: CaptureBundleError.hashMismatch(path: "ratings.json")) {
            try CaptureBundle.validate(at: url, format: "test.capture", maximumVersion: 1)
        }
        try FileManager.default.removeItem(at: url.appendingPathComponent("ratings.json"))
        #expect(throws: CaptureBundleError.missingFile("ratings.json")) {
            try CaptureBundle.validate(at: url, format: "test.capture", maximumVersion: 1)
        }
    }

    @Test func aNewerVersionIsRejectedNamingBothVersions() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try write(manifest(version: 3), in: folder)
        do {
            _ = try CaptureBundle.validate(at: url, format: "test.capture", maximumVersion: 1)
            Issue.record("accepted a newer version")
        } catch let error as CaptureBundleError {
            #expect(error == .unsupportedVersion(found: 3, maximum: 1))
            #expect(error.description == "The bundle is format version 3; this importer reads up to version 1.")
        }
        #expect(throws: CaptureBundleError.wrongFormat(found: "test.capture", expected: "other")) {
            try CaptureBundle.validate(at: url, format: "other", maximumVersion: 3)
        }
    }

    @Test func unknownFieldsAreIgnored() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try write(manifest(), in: folder)
        let manifestURL = url.appendingPathComponent("manifest.json")
        var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any])
        json["addedLater"] = ["x": 1]
        try JSONSerialization.data(withJSONObject: json).write(to: manifestURL)
        #expect(try CaptureBundle.validate(at: url, format: "test.capture", maximumVersion: 1).files.count == 2)
    }

    @Test func pathsMustStayInsideTheBundle() throws {
        for path in ["../x", "/x", "a//b", "a/./b", "", "manifest.json", "a\\b"] { #expect(!CaptureBundle.isSafe(path: path)) }
        #expect(CaptureBundle.isSafe(path: "sweeps/sweep-01.json"))
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("bad.bundle")
        #expect(throws: CaptureBundleError.unsafePath("../x")) {
            try CaptureBundle.write(manifest: manifest(), studio: Studio(controller: ""),
                                    payloads: [.init(path: "../x", role: "r", data: Data())], to: url)
        }
        #expect(throws: CaptureBundleError.duplicatePath("a")) {
            try CaptureBundle.write(manifest: manifest(), studio: Studio(controller: ""),
                                    payloads: [.init(path: "a", role: "r", data: Data()), .init(path: "a", role: "r", data: Data())], to: url)
        }
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(throws: CaptureBundleError.missingManifest) {
            try CaptureBundle.validate(at: folder, format: "test.capture", maximumVersion: 1)
        }
    }

    @Test func thePairHashIsTheOneTheMacSessionStores() throws {
        let a = Data("alternative a".utf8), b = Data("alternative b".utf8)
        // Independent of the library: name then hex digest, names sorted, hashed again.
        func hex(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }
        let expected = hex(Data(("A.tactiletrigger" + hex(a) + "B.tactiletrigger" + hex(b)).utf8))
        let files = ["B.tactiletrigger": b, "A.tactiletrigger": a]
        #expect(CalibrationAnswer.pairSHA256(files: files) == expected)

        let answer = CalibrationAnswer(session: "Practice", trial: 3, choice: .a, feltBoth: true, host: .init(mode: "trigger"),
                                       pairSHA256: expected, fidelity: .faithful, gain: 0.25, controllerModel: "DualSense",
                                       answeredAt: Date(timeIntervalSince1970: 1_800_000_000))
        #expect(answer.matchesPair(files: files))
        #expect(!answer.matchesPair(files: ["A.tactiletrigger": a, "B.tactiletrigger": Data("changed".utf8)]))
        let json = try #require(JSONSerialization.jsonObject(with: answer.encoded()) as? [String: Any])
        #expect(json["session"] as? String == "Practice" && json["trial"] as? Int == 3 && json["choice"] as? String == "A")
        #expect(json["feltBoth"] as? Bool == true && json["pairSHA256"] as? String == expected && json["fidelity"] as? String == "faithful")
        #expect(json["host"] as? [String: String] == ["app": "haptic-preview", "mode": "trigger"])
        #expect(try CalibrationAnswer(data: answer.encoded()) == answer)
        #expect(CalibrationAnswer.fileName(trial: 3) == "answer-03.json" && CalibrationAnswer.fileName(trial: 12) == "answer-12.json")
    }
}
