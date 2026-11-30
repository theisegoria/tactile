// Mixes the streamed PCM, parametric voices and rumble emulation into one
// 3 kHz stereo signal, rendered in 32-frame blocks by the pump.
//
// Real-time design: the pump's `render` never blocks and never allocates.
// Gains, rumble and the stop generation are atomics. New voices wait in a
// small pre-reserved queue under a mutex that producers (`play`) hold only
// for an append; `render` takes them with a try-lock, so a contended block
// just picks them up one period (10.67 ms) later. Playing voices live in a
// fixed pool owned by the render thread.

import Foundation
import Synchronization
public import TactileCore

public final class HapticsMixer: @unchecked Sendable {
    public let sampleRate: Float = Float(HapticsFormat.sampleRate)
    /// Interleaved stereo PCM at 3 kHz (from AudioTapSource / `enqueue`).
    public let stream: SPSCRingBuffer

    public static let maxVoices = 32
    /// While unprimed and below the prefill, a stream level that stays unchanged
    /// for this many pump periods (≈43 ms, about twice the default prefill) is
    /// taken as "the producer has finished" and played anyway. Well above a
    /// normal producer's callback period, so a live stream still fills the
    /// jitter buffer.
    static let stallTicksBeforePlaying = 4

    /// Voices played since the last `render` picked them up. `stopGeneration`
    /// is the count of `stopAll()` calls, bumped under the same lock.
    private struct Pending {
        var voices: [Voice] = []
        var seed: UInt32 = 1
        var stopGeneration: UInt64 = 0
    }
    private let pending: Mutex<Pending>
    private let pendingCount = Atomic<Int>(0)
    private let stopGeneration = Atomic<UInt64>(0)
    private let gainBits = Atomic<UInt32>(Float(1).bitPattern)
    private let streamGainBits = Atomic<UInt32>(Float(1).bitPattern)
    /// `left << 8 | right`.
    private let rumbleBits = Atomic<UInt16>(0)
    /// Voices in the render pool (published by `render` for `isIdle`).
    private let activeVoices = Atomic<Int>(0)

    // Render-thread state (the pump; one consumer at a time).
    private let pool: UnsafeMutablePointer<Voice>
    private var poolCount = 0
    private var seenStopGeneration: UInt64 = 0
    private var rumblePhase: (Float, Float) = (0, 0)
    /// Jitter buffer: stream playback starts (and restarts after running dry)
    /// only once this many frames are queued. Default 64 frames ≈ 21 ms.
    public let streamPrefillFrames: Int
    private var primed = false
    private var lastAvailable = 0
    private var stallTicks = 0
    private let streamEnded = Atomic<Bool>(false)
    private var quantizer = Quantizer8()
    private let scratch: UnsafeMutablePointer<Float>

    /// Frequencies used to emulate the legacy rumble motors on the voice coils.
    public static let rumbleLeftHz: Float = 55
    public static let rumbleRightHz: Float = 160

    public init(streamCapacityFrames: Int = 3000, streamPrefillFrames: Int = 64) {  // 1 s of buffer
        stream = SPSCRingBuffer(capacity: streamCapacityFrames * 2)
        self.streamPrefillFrames = max(0, streamPrefillFrames)
        scratch = .allocate(capacity: HapticsFormat.bytesPerReport)
        scratch.initialize(repeating: 0, count: HapticsFormat.bytesPerReport)
        pool = .allocate(capacity: Self.maxVoices)
        var p = Pending()
        p.voices.reserveCapacity(Self.maxVoices + 1)
        pending = Mutex(p)
    }

    deinit {
        pool.deinitialize(count: poolCount)
        pool.deallocate()
        scratch.deallocate()
    }

    /// Master gain 0…1.
    public func setGain(_ g: Float) {
        gainBits.store(Self.clamp(g, 1).bitPattern, ordering: .relaxed)
    }

    /// Gain of the streamed PCM 0…4.
    public func setStreamGain(_ g: Float) {
        streamGainBits.store(Self.clamp(g, 4).bitPattern, ordering: .relaxed)
    }

    /// The current master gain.
    public var gain: Float { Float(bitPattern: gainBits.load(ordering: .relaxed)) }

    private static func clamp(_ g: Float, _ upper: Float) -> Float { g.isNaN ? 0 : max(0, min(g, upper)) }

    /// Plays a parametric effect. Thread-safe; callable from any thread.
    public func play(_ effect: HapticEffect, side: HapticSide = .both) {
        pending.withLock { p in
            p.seed &+= 0x9E37_79B9
            if p.voices.count >= Self.maxVoices { p.voices.removeFirst() }  // keeps the reserved capacity
            p.voices.append(Voice(effect: effect, side: side, sampleRate: sampleRate, seed: p.seed))
            pendingCount.store(p.voices.count, ordering: .releasing)
        }
    }

    /// Emulates rumble motors as low-frequency tones on the voice coils. This is
    /// how rumble requests are honoured while audio haptics own the actuators.
    public func setRumble(_ r: Rumble) {
        rumbleBits.store(UInt16(r.left) << 8 | UInt16(r.right), ordering: .relaxed)
    }

    /// Stops every voice and rumble and drops all stream audio queued so far.
    /// Callable from any thread. Voices and rumble stop from the next rendered
    /// block on (voices played after this call are kept); the stream flush is
    /// carried out by the consumer (the pump) at the start of its next block,
    /// because only the consumer may move the ring's read index.
    public func stopAll() {
        pending.withLock { p in
            p.voices.removeAll(keepingCapacity: true)
            p.stopGeneration &+= 1
            pendingCount.store(0, ordering: .releasing)
            stopGeneration.store(p.stopGeneration, ordering: .releasing)
        }
        rumbleBits.store(0, ordering: .relaxed)
        streamEnded.store(false, ordering: .relaxed)
        stream.requestClear()
    }

    /// Tells the mixer the stream producer has finished (e.g. the end of a
    /// file), so whatever is buffered plays now even if it is shorter than
    /// the jitter-buffer prefill. Callable from the producer thread.
    public func finishStream() {
        streamEnded.store(true, ordering: .releasing)
    }

    /// Render thread: drops the pool after a `stopAll()` and moves newly
    /// played voices into it, without blocking.
    private func collectVoices() {
        let generation = stopGeneration.load(ordering: .acquiring)
        if generation != seenStopGeneration {
            pool.deinitialize(count: poolCount)
            poolCount = 0
            seenStopGeneration = generation
        }
        guard pendingCount.load(ordering: .acquiring) > 0 else { return }
        pending.withLockIfAvailable { p in
            if p.stopGeneration != seenStopGeneration {  // stopAll() ran after the check above
                pool.deinitialize(count: poolCount)
                poolCount = 0
                seenStopGeneration = p.stopGeneration
            }
            for v in p.voices {
                if poolCount == Self.maxVoices {  // drop the oldest (regions may overlap)
                    pool.deinitialize(count: 1)
                    pool.moveInitialize(from: pool + 1, count: poolCount - 1)
                    poolCount -= 1
                }
                (pool + poolCount).initialize(to: v)
                poolCount += 1
            }
            p.voices.removeAll(keepingCapacity: true)
            pendingCount.store(0, ordering: .releasing)
        }
    }

    /// Renders one report's worth (32 stereo frames) of signed 8-bit samples.
    /// Returns the number of stream frames that were missing (underrun).
    /// Missing stream audio is replaced by silence, never by stale data.
    /// Render thread only (the pump); never blocks or allocates once `out`
    /// has 64 elements.
    public func render(into out: inout [Int8]) -> Int {
        let n = HapticsFormat.framesPerReport
        if stream.applyPendingClear() {
            primed = false
            lastAvailable = 0
            stallTicks = 0
        }
        let ended = streamEnded.exchange(false, ordering: .acquiring)
        let available = stream.availableToRead / 2
        if !primed, available > 0 {
            // Start once the jitter buffer is full, when the producer said it
            // has finished, or when the level has not moved for several periods
            // (a short clip smaller than the prefill, from a producer that never
            // calls finishStream()).
            stallTicks = available == lastAvailable ? stallTicks + 1 : 0
            if available >= streamPrefillFrames || ended || stallTicks >= Self.stallTicksBeforePlaying {
                primed = true
            }
        }
        var got = 0
        var underrunFrames = 0
        if primed {
            got = stream.read(into: scratch, count: n * 2)
            if got < n * 2 {
                underrunFrames = (n * 2 - got) / 2
                primed = false  // ran dry: re-buffer before resuming
            }
        }
        if primed || got > 0 { stallTicks = 0 }
        // Level left after this block, so the next stall check compares like with like.
        lastAvailable = available - got / 2
        for i in got..<(n * 2) { scratch[i] = 0 }

        collectVoices()
        let gain = Float(bitPattern: gainBits.load(ordering: .relaxed))
        let streamGain = Float(bitPattern: streamGainBits.load(ordering: .relaxed))
        let rumble = rumbleBits.load(ordering: .relaxed)
        let lg = Float(rumble >> 8) / 255, rg = Float(rumble & 0xFF) / 255
        let dl = 2 * Float.pi * Self.rumbleLeftHz / sampleRate
        let dr = 2 * Float.pi * Self.rumbleRightHz / sampleRate
        if out.count != n * 2 { out = [Int8](repeating: 0, count: n * 2) }
        let voices = pool, count = poolCount
        out.withUnsafeMutableBufferPointer { o in
            for f in 0..<n {
                var l = scratch[2 * f] * streamGain
                var r = scratch[2 * f + 1] * streamGain
                for v in 0..<count where !voices[v].finished {
                    let x = voices[v].next()
                    switch voices[v].side {
                    case .left: l += x
                    case .right: r += x
                    case .both: l += x; r += x
                    }
                }
                if lg > 0 || rg > 0 {
                    // Heavy motor: both coils at a low frequency; light motor: right coil.
                    let heavy = lg * 0.8 * sin(rumblePhase.0)
                    let light = rg * 0.6 * sin(rumblePhase.1)
                    l += heavy
                    r += heavy + light
                    rumblePhase.0 += dl
                    rumblePhase.1 += dr
                    if rumblePhase.0 > 2 * .pi { rumblePhase.0 -= 2 * .pi }
                    if rumblePhase.1 > 2 * .pi { rumblePhase.1 -= 2 * .pi }
                }
                o[2 * f] = quantizer.quantize(softClip(l * gain))
                o[2 * f + 1] = quantizer.quantize(softClip(r * gain))
            }
        }
        // Compact the pool in place: drop finished voices, keep order.
        var kept = 0
        for v in 0..<poolCount {
            if pool[v].finished {
                (pool + v).deinitialize(count: 1)
            } else {
                if kept != v { (pool + kept).moveInitialize(from: pool + v, count: 1) }
                kept += 1
            }
        }
        poolCount = kept
        activeVoices.store(kept, ordering: .relaxed)
        return underrunFrames
    }

    /// True when nothing is playing (no voices, no rumble, empty stream).
    /// Lock-free; callable from any thread.
    public var isIdle: Bool {
        stream.availableToRead == 0
            && pendingCount.load(ordering: .acquiring) == 0
            && activeVoices.load(ordering: .relaxed) == 0
            && rumbleBits.load(ordering: .relaxed) == 0
    }

    @inline(__always) private func softClip(_ x: Float) -> Float {
        if x.isNaN { return 0 }  // a non-finite input sample must never reach Int8()
        if x > 1 { return 1 }
        if x < -1 { return -1 }
        return x
    }
}
