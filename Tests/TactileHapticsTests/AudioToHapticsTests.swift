// Audio-to-haptics analysis on synthetic signals: an impulse train, a slow
// swell, a noise burst and a regular burst of shots. Offline only.

import AVFAudio
import Foundation
import Testing
import TactileCore
@testable import TactileHaptics

private let rate = 48_000.0

private func silence(_ seconds: Double) -> [Float] { [Float](repeating: 0, count: Int(seconds * rate)) }

/// Single-sample impulses at `times`.
private func impulseTrain(_ times: [Double], length: Double) -> [Float] {
    var x = silence(length)
    for t in times { x[Int(t * rate)] = 1 }
    return x
}

/// An 80 Hz sine whose amplitude rises linearly to 1 over `rise` s and falls back over `fall` s.
private func swell(rise: Double = 1, fall: Double = 1) -> [Float] {
    let n = Int((rise + fall) * rate)
    return (0..<n).map { i in
        let t = Double(i) / rate
        let a = t < rise ? t / rise : max(0, 1 - (t - rise) / fall)
        return Float(a * sin(2 * .pi * 80 * t))
    }
}

/// Deterministic white noise (LCG) from `start` for `length` seconds.
private func noiseBurst(start: Double, length: Double, total: Double, amplitude: Float = 0.8) -> [Float] {
    var x = silence(total)
    var state: UInt32 = 0x1234_5678
    for i in Int(start * rate)..<min(x.count, Int((start + length) * rate)) {
        state = state &* 1_664_525 &+ 1_013_904_223
        x[i] = amplitude * (Float(state >> 8) / Float(1 << 24) * 2 - 1)
    }
    return x
}

/// Decaying 60 Hz thumps (a bass-heavy shot) at `times`.
private func thumps(_ times: [Double], length: Double) -> [Float] {
    var x = silence(length)
    for t0 in times {
        for i in Int(t0 * rate)..<min(x.count, Int((t0 + 0.15) * rate)) {
            let t = Double(i) / rate - t0
            x[i] += Float(exp(-t * 30) * sin(2 * .pi * 60 * t))
        }
    }
    return x
}

private func analyze(_ x: [Float], _ settings: AudioHapticSettings = .init()) -> AudioHapticAnalysis {
    AudioHapticAnalyzer.analyze(DecodedAudioClip(sampleRate: rate, channels: [x]), settings: settings)
}

@Suite struct AudioToHapticsTests {
    @Test func impulseTrainGivesOneClickPerImpulse() {
        let times = [0.1, 0.3, 0.5, 0.7, 0.9]
        let a = analyze(impulseTrain(times, length: 1.2))
        #expect(a.onsets.count == times.count)
        for (o, t) in zip(a.onsets, times) {
            #expect(abs(o.time - t) <= 0.01, "onset at \(o.time), impulse at \(t)")
            #expect(o.strength > 0.95)
            #expect(o.kind == .click)  // a flat spectrum is bright
            #expect(o.isWeaponLike)
        }
        let pattern = a.proposedPattern(name: "Impulses")
        let clicks = pattern.tracks.first { $0.id == "onsets" }!.events
        #expect(clicks.count == times.count)
        for e in clicks {
            guard case let .effect(.click(intensity, frequency), side) = e.action else { Issue.record("not a click"); continue }
            #expect(intensity > 0.9)
            #expect(frequency >= 250)  // bright source, high end of the range
            #expect(side == .both)
        }
    }

    @Test func impulseTrainProposesAutomaticFire() throws {
        // Five regular shots 0.2 s apart: Vibration at 5 Hz.
        let a = analyze(impulseTrain([0.1, 0.3, 0.5, 0.7, 0.9], length: 1.2))
        let entry = try #require(a.proposedTrigger())
        #expect(entry.spec == .vibration(position: 2, amplitude: 8, frequency: 5))
        #expect(throws: Never.self) { try entry.spec.effect() }
        // The pattern holds it from just before the first shot to after the last.
        let triggers = try #require(a.proposedPattern().tracks.first { $0.id == "triggers" })
        #expect(triggers.events.map(\.time) == [0.05, 1.05])
    }

    @Test func swellHasNoOnsetsAndARisingRumble() throws {
        let a = analyze(swell())
        #expect(a.onsets.isEmpty, "a slow swell is not a hit: \(a.onsets.map(\.time))")
        #expect(a.proposedTrigger() == nil)
        let rumble = try #require(a.proposedPattern().tracks.first { $0.id == "body" })
        #expect(rumble.events.count >= 6)
        // Levels rise to the middle and fall after; bass (80 Hz) goes to the heavy motor.
        let levels = rumble.events.map { e -> (Double, Int, Int) in
            guard case let .rumble(r, _) = e.action else { return (e.time, 0, 0) }
            return (e.time, Int(r.left), Int(r.right))
        }
        let peak = try #require(levels.max { $0.1 < $1.1 })
        #expect(abs(peak.0 - 1) < 0.2)
        #expect(levels.allSatisfy { $0.1 >= $0.2 })
        let early = levels.filter { $0.0 < 0.5 }.map(\.1)
        #expect(early == early.sorted())
        // Low centroid maps to the bottom of the haptic range.
        #expect(try #require(a.frame(at: 1)).lowShare > 0.9)
    }

    @Test func swellAsTonesFollowsTheBand() throws {
        var s = AudioHapticSettings()
        s.bodyStyle = .tone
        let body = try #require(analyze(swell(), s).proposedPattern().tracks.first { $0.id == "body" })
        #expect(!body.events.isEmpty)
        for e in body.events {
            guard case let .effect(.tone(_, frequency, duration), _) = e.action else { Issue.record("not a tone"); continue }
            #expect(frequency == 60)  // 80 Hz source → bottom of the range
            #expect(duration > 0)
        }
    }

    @Test func noiseBurstIsOneBrightOnset() throws {
        let a = analyze(noiseBurst(start: 0.3, length: 0.2, total: 1))
        try #require(a.onsets.count == 1)
        let o = a.onsets[0]
        #expect(abs(o.time - 0.3) <= 0.01)
        #expect(o.kind == .click)
        #expect(o.centroidHz > 5_000)
        #expect(o.lowShare < 0.05)
        // A single sharp transient proposes a Weapon effect.
        let entry = try #require(a.proposedTrigger())
        guard case let .weapon(start, end, strength) = entry.spec else { Issue.record("not weapon: \(entry.spec)"); return }
        #expect(start == 2 && end > start && strength >= 6)
        // The body covers the burst only.
        let body = try #require(a.proposedPattern().tracks.first { $0.id == "body" })
        let first = try #require(body.events.first), last = try #require(body.events.last)
        guard case let .rumble(_, d) = last.action else { Issue.record("not rumble"); return }
        #expect(first.time >= 0.25 && last.time + d <= 0.6)
    }

    @Test func bassHitsAreThudsAndAHeavyTrigger() throws {
        let a = analyze(thumps([0.2], length: 0.8))
        try #require(a.onsets.count == 1)
        #expect(a.onsets[0].kind == .thud)
        let effect = a.proposedPattern().tracks[0].events[0].action
        guard case .effect(.impact, _) = effect else { Issue.record("expected an impact, got \(effect)"); return }
        #expect(a.proposedTrigger()?.spec == .weapon(start: 3, end: 7, strength: 8))
    }

    @Test func sensitivityAndGapControlOnsets() {
        // Two hits 30 ms apart merge under the default 60 ms gap, split under 20 ms.
        let x = impulseTrain([0.2, 0.23], length: 0.5)
        #expect(analyze(x).onsets.count == 1)
        var s = AudioHapticSettings(); s.minimumOnsetGap = 0.02
        #expect(analyze(x, s).onsets.count == 2)
        // A quiet second hit (−16 dB) needs higher sensitivity once the first one's decay is in the way.
        var quiet = noiseBurst(start: 0.1, length: 0.3, total: 0.8, amplitude: 0.8)
        for (i, v) in noiseBurst(start: 0.25, length: 0.05, total: 0.8, amplitude: 0.8).enumerated() { quiet[i] += v * 0.16 }
        var low = AudioHapticSettings(); low.sensitivity = 0
        var high = AudioHapticSettings(); high.sensitivity = 1
        #expect(analyze(quiet, low).onsets.count <= analyze(quiet, high).onsets.count)
    }

    @Test func analysisIsDeterministicAndStereoAverages() throws {
        let x = noiseBurst(start: 0.1, length: 0.1, total: 0.5)
        let a = analyze(x), b = analyze(x)
        #expect(a == b)
        #expect(try a.proposedPattern().encoded() == b.proposedPattern().encoded())
        let stereo = AudioHapticAnalyzer.analyze(DecodedAudioClip(sampleRate: rate, channels: [x, x]))
        #expect(stereo.onsets.map(\.time) == a.onsets.map(\.time))
    }

    @Test func proposalRoundTripsThroughTheFormat() throws {
        let p = analyze(impulseTrain([0.1, 0.3, 0.5], length: 0.8)).proposedPattern(name: "Round trip")
        let back = try HapticPattern(data: p.encoded())
        #expect(back == p)
        #expect(try HapticPatternRenderer.renderOffline(back).frameCount > 0)
    }

    @Test func silenceAndEmptyInput() {
        let a = analyze(silence(0.5))
        #expect(a.onsets.isEmpty && a.proposedTrigger() == nil)
        #expect(a.proposedPattern().tracks.flatMap(\.events).isEmpty)
        let empty = AudioHapticAnalyzer.analyze(DecodedAudioClip(sampleRate: rate, channels: []))
        #expect(empty.frames.isEmpty && empty.duration == 0)
        #expect(empty.peaks(bucketCount: 10).isEmpty)
    }

    @Test func overviewPeaks() {
        let a = analyze(impulseTrain([0.25], length: 1))
        let peaks = a.peaks(bucketCount: 4)
        #expect(peaks.count == 4)
        #expect(peaks[1].max == 1 && peaks[0].max == 0)
        #expect(a.peaks(bucketCount: 2, from: 0.5, to: 1).allSatisfy { $0.max == 0 })
    }

    @Test func decodesAFileOffline() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tactile-a2h-\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: url) }
        try writeTestCAF(impulseTrain([0.1, 0.4], length: 0.6), sampleRate: rate, to: url)
        let a = try AudioHapticAnalyzer.analyze(contentsOf: url)
        #expect(a.onsets.count == 2)
        #expect(throws: AudioHapticAnalyzer.Failure.self) {
            try AudioHapticAnalyzer.analyze(contentsOf: url.appendingPathExtension("missing"))
        }
    }

    @Test func frequencyMapping() {
        #expect(AudioHapticAnalyzer.hapticFrequency(forCentroid: 20) == 60)
        #expect(AudioHapticAnalyzer.hapticFrequency(forCentroid: 80) == 60)
        #expect(AudioHapticAnalyzer.hapticFrequency(forCentroid: 8_000) == 320)
        #expect(AudioHapticAnalyzer.hapticFrequency(forCentroid: 20_000) == 320)
        let mid = AudioHapticAnalyzer.hapticFrequency(forCentroid: 800)
        #expect(mid > 120 && mid < 160)
    }
}

/// Writes mono float samples to a CAF with AVAudioFile (offline; no device).
func writeTestCAF(_ x: [Float], sampleRate: Double, to url: URL) throws {
    let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
    let file = try AVAudioFile(forWriting: url, settings: format.settings)
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(x.count))!
    buffer.frameLength = AVAudioFrameCount(x.count)
    for i in x.indices { buffer.floatChannelData![0][i] = x[i] }
    try file.write(from: buffer)
}
