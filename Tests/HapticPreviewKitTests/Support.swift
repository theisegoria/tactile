// Shared helpers for the Haptic Preview tests. Nothing here touches a
// controller: every test runs on `RecordingControllerOutput`.

import Foundation
import Testing
import TactileCore
import TactileHaptics
@testable import HapticPreviewKit

let repositoryRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let formatSamples = repositoryRoot.appendingPathComponent("Samples/Formats")
let librarySamples = repositoryRoot.appendingPathComponent("Samples/Library")

/// A fresh folder under the temporary directory, removed by the caller's `defer`.
func scratchFolder(_ name: String = "preview") throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("haptic-preview-\(name)-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// A sleep that returns at once, so a clip's clock runs through in order.
let instantSleep: @Sendable (Double) async -> Void = { _ in }

func closeTo(_ a: Double, _ b: Double, _ tolerance: Double = 1e-6) -> Bool { abs(a - b) <= tolerance }
func closeTo(_ a: Float, _ b: Float, _ tolerance: Float = 1e-5) -> Bool { abs(a - b) <= tolerance }

/// A sampled actuator clip in the WAV container Haptic Composer bakes: PCM,
/// two channels, 3,000 Hz, 16-bit, the signed 8-bit drive in the high byte.
func actuatorWAV(_ samples: [Int8]) -> Data {
    let frames = samples.count / 2
    var data = Data()
    func u16(_ n: Int) {
        data.append(UInt8(truncatingIfNeeded: n))
        data.append(UInt8(truncatingIfNeeded: n >> 8))
    }
    func u32(_ n: Int) { u16(n); u16(n >> 16) }
    data.append(contentsOf: "RIFF".utf8)
    u32(36 + 4 * frames)
    data.append(contentsOf: "WAVEfmt ".utf8)
    u32(16); u16(1); u16(2); u32(3000); u32(12000); u16(4); u16(16)
    data.append(contentsOf: "data".utf8)
    u32(4 * frames)
    for x in samples { u16(Int(x) << 8) }
    return data
}

/// Interleaved left/right drive: a sine on each side.
func sineDrive(seconds: Double, leftHz: Double, rightHz: Double, amplitude: Double) -> [Int8] {
    let frames = Int(seconds * 3000)
    var out: [Int8] = []
    out.reserveCapacity(frames * 2)
    for i in 0..<frames {
        let t = Double(i) / 3000
        out.append(Int8((amplitude * 127 * sin(2 * .pi * leftHz * t)).rounded()))
        out.append(Int8((amplitude * 127 * sin(2 * .pi * rightHz * t)).rounded()))
    }
    return out
}

/// A ten-zone right-trigger document, as a calibration pair carries.
func tenZoneTrigger(_ strengths: [Int]) throws -> Data {
    try TriggerDocument(name: "Material resistance", effects: [
        TriggerDocumentEntry(id: "press", side: .right, spec: .multiplePositionFeedback(strengths: strengths)),
    ]).encoded()
}
