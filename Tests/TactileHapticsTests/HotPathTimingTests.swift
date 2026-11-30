// CPU-time measurements of the real-time paths: report encoding, the audio →
// haptics path (filter chain, resampler, PCM input) and the mixer render the
// pump runs every 10.67 ms. Each test prints `TIMING <name>: …` lines (thread
// CPU time, so a loaded machine inflates them less than wall time) and checks
// a generous real-time budget, so a pathological regression fails while
// ordinary machine noise does not.
//
// Representative numbers come from a release build:
//   swift test -c release -Xswiftc -enable-testing --filter HotPathTiming

import Darwin
import Foundation
import Testing
import TactileCore
@testable import TactileHaptics

private func threadCPUNanos() -> UInt64 { clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) }

/// Runs `body` `repeats` times and returns the best (lowest) CPU time in ns.
private func bestCPU(repeats: Int = 5, _ body: () -> Void) -> UInt64 {
    var best = UInt64.max
    for _ in 0..<repeats {
        let t0 = threadCPUNanos()
        body()
        best = min(best, threadCPUNanos() - t0)
    }
    return best
}

private func report(_ name: String, _ ns: UInt64, per units: Int, unit: String) {
    let each = Double(ns) / Double(max(units, 1))
    print(String(format: "TIMING %@: %.0f ns per %@ (%.3f ms total)", name, each, unit, Double(ns) / 1e6))
}

private func tone(_ f: Double, rate: Double, frames: Int, amp: Float = 0.5) -> [Float] {
    (0..<frames).map { amp * Float(sin(2 * .pi * f * Double($0) / rate)) }
}

@Suite(.serialized) struct HotPathTimingTests {
    /// One second of 48 kHz stereo through the resampler alone.
    @Test func resampler48kStereo() {
        let input = tone(150, rate: 48000, frames: 48000)
        var out: [Float] = []
        out.reserveCapacity(4096)
        let ns = bestCPU {
            var l = StreamingResampler(inputRate: 48000), r = StreamingResampler(inputRate: 48000)
            input.withUnsafeBufferPointer { p in
                var i = 0
                while i < p.count {  // 10 ms blocks, like an audio tap
                    let block = UnsafeBufferPointer(rebasing: p[i..<min(i + 480, p.count)])
                    out.removeAll(keepingCapacity: true)
                    l.process(block, into: &out)
                    r.process(block, into: &out)
                    i += 480
                }
            }
        }
        report("resampler 48k stereo, 1 s", ns, per: 100, unit: "10 ms block")
        // Real time is 1 s of audio per second; allow 25 % of a core even in debug.
        #expect(ns < 250_000_000)
    }

    /// One second of 48 kHz stereo through filter chain + resampler + ring
    /// (`HapticAudioPipeline`, the system-audio path).
    @Test func audioPipeline48kStereo() {
        let mixer = HapticsMixer()
        let pipeline = HapticAudioPipeline(mixer: mixer, inputRate: 48000, settings: .music)
        let left = tone(80, rate: 48000, frames: 480), right = tone(120, rate: 48000, frames: 480)
        let drain = UnsafeMutablePointer<Float>.allocate(capacity: 8192)
        defer { drain.deallocate() }
        let ns = bestCPU {
            left.withUnsafeBufferPointer { l in
                right.withUnsafeBufferPointer { r in
                    for _ in 0..<100 {
                        pipeline.process(channels: [l, r])
                        _ = mixer.stream.read(into: drain, count: 8192)
                    }
                }
            }
        }
        report("audio pipeline 48k stereo, 1 s", ns, per: 100, unit: "10 ms block")
        #expect(ns < 300_000_000)
    }

    /// The pump's per-tick render with eight voices and a full stream.
    @Test func mixerRender() {
        let mixer = HapticsMixer(streamPrefillFrames: 0)
        var samples = [Int8](repeating: 0, count: HapticsFormat.bytesPerReport)
        let pcm = [Float](repeating: 0.25, count: 64)
        let ticks = 3000
        let ns = bestCPU {
            mixer.stopAll()
            for k in 0..<8 { mixer.play(.tone(intensity: 0.1, frequency: Float(60 + 20 * k), duration: 600)) }
            mixer.setRumble(Rumble(left: 80, right: 40))
            for _ in 0..<ticks {
                mixer.stream.write(pcm)
                _ = mixer.render(into: &samples)
            }
        }
        report("mixer render (8 voices, rumble, stream)", ns, per: ticks, unit: "tick")
        // A tick is 10 667 µs; the pump's time-constraint budget is 1 ms.
        #expect(Double(ns) / Double(ticks) < 500_000)
    }

    /// Report 0x32 encoding including the CRC, as the pump does every tick.
    @Test func reportEncoding() {
        var builder = HapticsReportBuilder()
        let samples = (0..<64).map { Int8(truncatingIfNeeded: $0 * 3) }
        let count = 20_000
        var sink = 0
        let ns = bestCPU {
            for _ in 0..<count { sink &+= Int(builder.build(samples: samples)[140]) }
        }
        report("report 0x32 build + CRC", ns, per: count, unit: "report")
        #expect(sink != Int.min)
        #expect(Double(ns) / Double(count) < 200_000)
    }

    /// Offline render of a busy pattern (what the pattern player does before playback).
    @Test func patternRender() throws {
        var events: [HapticPatternEvent] = []
        for i in 0..<200 {
            let t = Double(i) * 0.05
            events.append(HapticPatternEvent(time: t, .effect(i % 2 == 0 ? .click() : .impact(intensity: 0.6), side: .both)))
        }
        events.append(HapticPatternEvent(time: 0, .rumble(Rumble(left: 100, right: 50), duration: 8)))
        let pattern = HapticPattern(name: "bench", tracks: [HapticPatternTrack(name: "fx", events: events)])
        var frames = 0
        let ns = bestCPU(repeats: 3) {
            frames = (try? HapticPatternRenderer.renderOffline(pattern))?.frameCount ?? 0
        }
        #expect(frames > 0)
        report("pattern offline render (10 s, 201 events)", ns, per: max(frames / 32, 1), unit: "32-frame block")
        #expect(ns < 2_000_000_000)
    }
}
