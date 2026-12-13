// P1-1: the phone as host for Haptic Composer's paired calibration trials.
// The session folder here is built the way Composer's `calibrate pair` lays it
// out (docs/Calibration.md in haptic-composer): `pair-NN/A.<ext>` and `B.<ext>`.

import Foundation
import Testing
import CryptoKit
import TactileCore
import CompanionFormat
@testable import HapticPreviewKit

@MainActor
@Suite struct CalibrationTests {
    private let low = [0, 0, 1, 1, 2, 2, 3, 3, 4, 4], high = [0, 1, 2, 3, 4, 5, 6, 7, 8, 8]

    private func triggerPair(in session: URL, number: Int = 3) throws -> URL {
        let folder = session.appendingPathComponent(String(format: "pair-%02d", number))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try tenZoneTrigger(low).write(to: folder.appendingPathComponent("A.tactiletrigger"))
        try tenZoneTrigger(high).write(to: folder.appendingPathComponent("B.tactiletrigger"))
        return folder
    }

    private func drivePair(in session: URL) throws -> URL {
        let folder = session.appendingPathComponent("pair-04")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func drive(_ amplitude: Double) -> Data {
            Data(sineDrive(seconds: 0.3, leftHz: 100, rightHz: 100, amplitude: amplitude).map { UInt8(bitPattern: $0) })
        }
        try drive(0.25).write(to: folder.appendingPathComponent("A.s8"))
        try drive(0.65).write(to: folder.appendingPathComponent("B.s8"))
        return folder
    }

    /// Composer's own pair digest, written out again here.
    private func composerDigest(_ folder: URL) throws -> String {
        func hex(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
        var joined = ""
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() {
            joined += name + hex(try Data(contentsOf: folder.appendingPathComponent(name)))
        }
        return hex(Data(joined.utf8))
    }

    private func host(_ output: RecordingControllerOutput) -> CalibrationHost {
        let player = PreviewPlayer(output: output, sleep: instantSleep)
        return CalibrationHost(player: player, applier: TriggerApplier(output: output, sleep: instantSleep),
                               now: { Date(timeIntervalSince1970: 1_800_000_000) })
    }

    @Test func aMaterialResistancePairIsAnsweredOnThePhone() async throws {
        let session = try scratchFolder("session")
        defer { try? FileManager.default.removeItem(at: session) }
        let folder = try triggerPair(in: session)
        let trial = try CalibrationTrial.load(folder: folder)
        #expect(trial.number == 3 && trial.fidelity == .faithful && trial.hostMode == "trigger")
        let expectedDigest = try composerDigest(folder)
        #expect(trial.pairSHA256 == expectedDigest)

        let output = RecordingControllerOutput()
        let host = host(output)
        host.beginSession(named: "Practice")
        #expect(host.lockedGain == 0.25)
        #expect(try host.open(trial) == nil)

        // Choosing before both alternatives were played, or without the confirmation, is refused.
        #expect(throws: CalibrationError.needsBothAlternatives) { try host.answer(.a, feltBoth: true) }
        try await host.play(.a)
        #expect(throws: CalibrationError.needsBothAlternatives) { try host.answer(.a, feltBoth: true) }
        // Changing the gain mid-session has no effect on the pair.
        host.player.triggerGain = 1
        try await host.play(.b)
        try await host.play(.a)
        #expect(throws: CalibrationError.needsFeltBoth) { try host.answer(.b, feltBoth: false) }
        #expect(throws: CalibrationError.skipTakesNoConfirmation) { try host.answer(.skip, feltBoth: true) }

        // Both alternatives went to the right trigger as ten zones at the held 25%.
        func zones(_ strengths: [Int]) -> TriggerCommand { .feedbackZones(resistiveStrengths: strengths.map { Float($0) / 8 * 0.25 }) }
        #expect(output.triggerCommands(.right) == [zones(low), zones(high), zones(low)])
        #expect(output.triggerCommands(.left).isEmpty)
        #expect(host.lastResult?.message == "Trigger mode: feedback, status: feedbackReady")

        let answer = try host.answer(.b, feltBoth: true)
        #expect(answer == CalibrationAnswer(
            session: "Practice", trial: 3, choice: .b, feltBoth: true, host: .init(app: "haptic-preview", mode: "trigger"),
            pairSHA256: expectedDigest, fidelity: .faithful, gain: 0.25, controllerModel: "Simulated DualSense",
            answeredAt: Date(timeIntervalSince1970: 1_800_000_000)))
        // Answering releases the trigger, and an answer is final.
        #expect(output.calls.last?.call == .stopAll && host.trial == nil)
        #expect(throws: CalibrationError.alreadyAnswered(3)) { try host.open(trial) }

        // The answer file survives the trip to the Mac and still matches the untouched pair.
        let store = ClipStore(root: session.appendingPathComponent("phone"))
        let file = try store.save(answer)
        #expect(file.lastPathComponent == "answer-03.json")
        let read = try CalibrationAnswer(data: Data(contentsOf: file))
        func pairFiles() throws -> [String: Data] {
            var files: [String: Data] = [:]
            for name in ["A.tactiletrigger", "B.tactiletrigger"] { files[name] = try Data(contentsOf: folder.appendingPathComponent(name)) }
            return files
        }
        let untouched = try pairFiles()
        #expect(read == answer && read.matchesPair(files: untouched))
        // A changed pair file is rejected by its hash.
        try tenZoneTrigger([8, 8, 8, 8, 8, 8, 8, 8, 8, 8]).write(to: folder.appendingPathComponent("B.tactiletrigger"))
        let changed = try pairFiles()
        #expect(!read.matchesPair(files: changed))
    }

    @Test func aSampledTrialIsMarkedApproximateAndSkippedByDefault() async throws {
        let session = try scratchFolder("approximate")
        defer { try? FileManager.default.removeItem(at: session) }
        let trial = try CalibrationTrial.load(folder: try drivePair(in: session))
        #expect(trial.fidelity == .approximate && trial.hostMode == "rendered" && trial.number == 4)

        let output = RecordingControllerOutput()
        let skipping = host(output)
        skipping.beginSession(named: "Practice")
        let skipped = try #require(try skipping.open(trial))
        #expect(skipped.choice == .skip && !skipped.feltBoth && skipped.fidelity == .approximate)
        #expect(skipped.skipReason == CalibrationHost.approximateSkipReason)
        #expect(output.hapticEvents(.leftHandle).isEmpty && skipping.trial == nil)
        let json = try #require(JSONSerialization.jsonObject(with: skipped.encoded()) as? [String: Any])
        #expect(json["fidelity"] as? String == "approximate" && json["choice"] as? String == "skip")

        // Allowed, it plays in rendered mode and the answer still says approximate.
        let allowing = host(output)
        allowing.allowsApproximateTrials = true
        allowing.beginSession(named: "Practice")
        #expect(try allowing.open(trial) == nil)
        try await allowing.play(.a)
        try await allowing.play(.b)
        #expect(output.hapticEvents(.leftHandle).count == 2)
        let answer = try allowing.answer(.tie, feltBoth: true)
        #expect(answer.fidelity == .approximate && answer.choice == .tie && answer.host.mode == "rendered" && answer.skipReason == nil)
    }

    @Test func theGainIsHeldUntilTheSessionEnds() throws {
        let output = RecordingControllerOutput()
        let host = host(output)
        host.player.triggerGain = 0.5
        host.beginSession(named: "One")
        host.player.triggerGain = 0.9
        host.beginSession(named: "One")
        #expect(host.lockedGain == 0.5 && host.isSessionActive)
        host.beginSession(named: "Two")
        #expect(host.lockedGain == 0.9)
        host.endSession()
        #expect(host.lockedGain == nil && !host.isSessionActive && output.calls.last?.call == .stopAll)
        #expect(throws: CalibrationError.noTrial) { try host.answer(.skip, feltBoth: false) }
    }

    @Test func onlyAProperPairLoads() throws {
        let session = try scratchFolder("pairs")
        defer { try? FileManager.default.removeItem(at: session) }
        let fm = FileManager.default
        func folder(_ name: String, _ files: [String: Data]) throws -> URL {
            let url = session.appendingPathComponent(name)
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            for (file, data) in files { try data.write(to: url.appendingPathComponent(file)) }
            return url
        }
        let a = try tenZoneTrigger(low), b = try tenZoneTrigger(high)
        #expect(throws: CalibrationError.notAPair("expected exactly two files, A and B")) {
            try CalibrationTrial.load(folder: try folder("pair-01", ["A.tactiletrigger": a]))
        }
        #expect(throws: CalibrationError.notAPair("expected A and B with the same extension")) {
            try CalibrationTrial.load(folder: try folder("pair-02", ["A.tactiletrigger": a, "B.s8": Data([1, 2])]))
        }
        #expect(throws: CalibrationError.notAPair("A and B are the same file")) {
            try CalibrationTrial.load(folder: try folder("pair-05", ["A.tactiletrigger": a, "B.tactiletrigger": a]))
        }
        #expect(throws: CalibrationError.unsupportedFiles("wav")) {
            try CalibrationTrial.load(folder: try folder("pair-06", ["A.wav": a, "B.wav": b]))
        }
        let unnamed = try folder("somewhere", ["A.tactiletrigger": a, "B.tactiletrigger": b])
        #expect(throws: CalibrationError.self) { try CalibrationTrial.load(folder: unnamed) }
        #expect(try CalibrationTrial.load(folder: unnamed, number: 9).number == 9)
        #expect(CalibrationTrial.number(inFolderNamed: "pair-12") == 12 && CalibrationTrial.number(inFolderNamed: "pair-x") == nil)

        // The store keeps the pair's file names, so the hash is unchanged on the phone.
        let store = ClipStore(root: session.appendingPathComponent("phone"))
        let source = try folder("pair-07", ["A.tactiletrigger": a, "B.tactiletrigger": b])
        let copy = try store.importPair(from: source, session: "Practice/One")
        #expect(copy.path.hasSuffix("Calibration/Practice-One/pair-07"))
        let copied = try CalibrationTrial.load(folder: copy).pairSHA256, original = try CalibrationTrial.load(folder: source).pairSHA256
        #expect(copied == original)
    }
}
