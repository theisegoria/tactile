// Regression tests for the real-time path rework (tabulated resampler,
// lock-free mixer hand-off, pointer-based audio pipeline).

import Foundation
import Testing
import TactileCore
@testable import TactileHaptics

/// The resampler as it was before the kernel was tabulated: direct
/// evaluation of the Blackman-windowed sinc in Double for every tap.
private func referenceResample(_ input: [Float], inputRate: Double, halfWidth: Int = 12) -> [Float] {
    let outputRate = 3000.0
    let step = inputRate / outputRate
    let cutoff = 0.45 * min(1.0, outputRate / inputRate)
    let radius = max(1, Int((Double(halfWidth) / (2 * cutoff)).rounded(.up)))
    func kernel(_ x: Double) -> Double {
        let r = Double(radius)
        if abs(x) >= r { return 0 }
        let s = x == 0 ? 2 * cutoff : sin(2 * .pi * cutoff * x) / (.pi * x)
        return s * (0.42 + 0.5 * cos(.pi * x / r) + 0.08 * cos(2 * .pi * x / r))
    }
    var out: [Float] = []
    var next = 0.0
    while next + Double(radius) <= Double(input.count - 1) {
        let base = Int(next.rounded(.down))
        var acc = 0.0
        for k in (base - radius + 1)...(base + radius) where k >= 0 && k < input.count {
            acc += Double(input[k]) * kernel(Double(k) - next)
        }
        out.append(Float(acc))
        next += step
    }
    return out
}

@Suite struct TabulatedResamplerTests {
    @Test(arguments: [48_000.0, 44_100.0, 16_000.0, 8_000.0, 2_000.0])
    func matchesDirectEvaluation(rate: Double) {
        // A chirp plus noise exercises every fractional phase.
        var rng = SystemRandomNumberGenerator()
        let n = Int(rate * 0.25)
        let input: [Float] = (0..<n).map { i in
            let t = Double(i) / rate
            return Float(0.6 * sin(2 * .pi * (40 + 600 * t) * t)) + Float.random(in: -0.1...0.1, using: &rng)
        }
        var r = StreamingResampler(inputRate: rate)
        var out: [Float] = []
        // Odd block sizes: the streaming state must not depend on block boundaries.
        var i = 0, block = 1
        while i < n {
            let end = min(n, i + block)
            input[i..<end].withUnsafeBufferPointer { r.process($0, into: &out) }
            i = end
            block = block % 97 + 13
        }
        let reference = referenceResample(input, inputRate: rate)
        #expect(out.count == reference.count)
        let worst = zip(out, reference).map { abs($0 - $1) }.max() ?? 0
        #expect(worst < 2e-4, "max deviation \(worst) at \(rate) Hz")
    }

    @Test func copiesKeepValueSemantics() {
        var a = StreamingResampler(inputRate: 48_000)
        var sink: [Float] = []
        a.process([Float](repeating: 0.5, count: 2000), into: &sink)
        var b = a  // shares history until one of them writes
        var outA: [Float] = [], outB: [Float] = []
        a.process([Float](repeating: -0.5, count: 2000), into: &outA)
        b.process([Float](repeating: 0.5, count: 2000), into: &outB)
        #expect(outA != outB)
        #expect(outB.last! > 0.45 && outA.last! < -0.45)
    }
}

@Suite struct MixerHandOffTests {
    @Test func voiceCapKeepsTheNewest() {
        let m = HapticsMixer()
        for _ in 0..<40 { m.play(.tone(intensity: 0.01, frequency: 100, duration: 1)) }
        var out: [Int8] = []
        _ = m.render(into: &out)
        #expect(!m.isIdle)
        // 32 voices of 0.01 sum to at most 0.32 before quantisation.
        #expect(out.allSatisfy { abs(Int($0)) <= 42 })
    }

    @Test func gainAndRumbleAreAppliedWithoutLocks() {
        let m = HapticsMixer()
        m.setGain(0)
        m.setRumble(Rumble(left: 255, right: 255))
        var out: [Int8] = []
        for _ in 0..<3 { _ = m.render(into: &out) }
        #expect(out.allSatisfy { $0 == 0 })
        m.setGain(.nan)  // treated as 0, never NaN in the signal
        _ = m.render(into: &out)
        #expect(out.allSatisfy { $0 == 0 })
        m.setGain(1)
        _ = m.render(into: &out)
        #expect(out.contains { $0 != 0 })
        #expect(m.gain == 1)
    }

    @Test func voicesPlayedDuringRendersAreNeverLost() async {
        let m = HapticsMixer()
        let renders = Task.detached {
            var out: [Int8] = []
            var heard = 0
            for _ in 0..<2000 { _ = m.render(into: &out); if out.contains(where: { $0 != 0 }) { heard += 1 } }
            return heard
        }
        for _ in 0..<200 { m.play(.click()) }
        let heard = await renders.value
        var out: [Int8] = []
        for _ in 0..<4 { _ = m.render(into: &out) }  // drain anything still pending
        #expect(heard > 0)
        #expect(m.isIdle)
    }
}

@Suite struct PointerAudioPathTests {
    @Test func interleavedRingWritesWholeFramesOnly() {
        let ring = SPSCRingBuffer(capacity: 7)  // 7 usable samples: 3 whole frames
        let l: [Float] = [1, 2, 3, 4], r: [Float] = [-1, -2, -3, -4]
        let n = ring.writeInterleaved(left: l, right: r, frames: 4)
        #expect(n == 3)
        #expect(ring.availableToRead == 6)
        let out = UnsafeMutablePointer<Float>.allocate(capacity: 6)
        defer { out.deallocate() }
        _ = ring.read(into: out, count: 6)
        #expect(Array(UnsafeBufferPointer(start: out, count: 6)) == [1, -1, 2, -2, 3, -3])
    }

    @Test func pipelinePointerAndArrayPathsAgree() {
        let left = (0..<4800).map { Float(sin(Double($0) * 0.02)) * 0.5 }
        let right = (0..<4800).map { Float(cos(Double($0) * 0.03)) * 0.5 }
        let m1 = HapticsMixer(), m2 = HapticsMixer()
        let a = HapticAudioPipeline(mixer: m1, inputRate: 48_000, settings: .game)
        let b = HapticAudioPipeline(mixer: m2, inputRate: 48_000, settings: .game)
        let interleaved = zip(left, right).flatMap { [$0, $1] }
        let wa = left.withUnsafeBufferPointer { l in right.withUnsafeBufferPointer { r in a.process(left: l, right: r) } }
        let wb = interleaved.withUnsafeBufferPointer { b.process(interleaved: $0, channelCount: 2) }
        #expect(wa == wb && wa > 250)
        let x = UnsafeMutablePointer<Float>.allocate(capacity: 2 * wa), y = UnsafeMutablePointer<Float>.allocate(capacity: 2 * wb)
        defer { x.deallocate(); y.deallocate() }
        _ = m1.stream.read(into: x, count: 2 * wa)
        _ = m2.stream.read(into: y, count: 2 * wb)
        #expect(Array(UnsafeBufferPointer(start: x, count: 2 * wa)) == Array(UnsafeBufferPointer(start: y, count: 2 * wb)))
    }

    @Test func nonFiniteCompressorThresholdTurnsCompressionOff() {
        for threshold in [-Float.infinity, .infinity, .nan] {
            var settings = HapticFilterSettings.music
            settings.compressorThresholdDB = threshold
            var chain = HapticFilterChain(settings: settings, sampleRate: 48_000)
            var samples = (0..<4800).map { Float(sin(Double($0) * 0.05)) }
            chain.process(&samples)
            #expect(samples.allSatisfy { $0.isFinite }, "threshold \(threshold)")
            #expect(samples.contains { $0 != 0 })
        }
    }

    @Test func droppedFramesAreCountedAtomically() {
        let mixer = HapticsMixer(streamCapacityFrames: 10)
        let input = PCMInput(mixer: mixer, inputRate: 3000)
        let block = [Float](repeating: 0.2, count: 400)
        input.feed(interleaved: block, channelCount: 1)
        #expect(input.droppedFrames > 0)
        #expect(mixer.stream.availableToRead % 2 == 0)
    }
}
