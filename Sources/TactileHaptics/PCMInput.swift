// Float PCM input at any rate/channel count → 3 kHz stereo into the mixer.

import Foundation
import Synchronization

/// Converts incoming float PCM to the haptics format and writes it to a mixer's
/// stream buffer. Not thread-safe: use one instance per producer thread.
///
/// Real-time safe on the producer thread: `feed(left:right:)` and
/// `feed(interleaved:channelCount:)` with a pointer neither allocate (for
/// callbacks up to `reservedInputFrames` frames, larger ones grow the buffers
/// once) nor lock.
public final class PCMInput: @unchecked Sendable {
    public let mixer: HapticsMixer
    public private(set) var inputRate: Double
    private var left: StreamingResampler
    private var right: StreamingResampler
    private var outL: [Float] = []
    private var outR: [Float] = []
    /// Planar scratch for interleaved input.
    private var planarL: [Float] = []
    private var planarR: [Float] = []
    private let dropped = Atomic<Int>(0)
    /// Input frames per callback that are handled without allocating.
    public static let reservedInputFrames = 16_384

    /// Frames dropped because the stream buffer was full. Readable from any thread.
    public var droppedFrames: Int { dropped.load(ordering: .relaxed) }

    public init(mixer: HapticsMixer, inputRate: Double) {
        self.mixer = mixer
        self.inputRate = inputRate
        left = StreamingResampler(inputRate: inputRate)
        right = StreamingResampler(inputRate: inputRate)
        reserve(inputFrames: Self.reservedInputFrames)
    }

    /// Output capacity for `inputFrames` at the current rate, plus the flush tail.
    private func reserve(inputFrames: Int) {
        let rate = StreamingResampler.sanitize(inputRate, fallback: 3000)
        let outFrames = Int((Double(inputFrames) * 3000 / rate).rounded(.up)) + Int(left.latencyOutputSamples) + 8
        if outL.capacity < outFrames { outL.reserveCapacity(outFrames) }
        if outR.capacity < outFrames { outR.reserveCapacity(outFrames) }
    }

    /// Resets filters for a new input rate. Rates outside
    /// `StreamingResampler.supportedRates` are clamped by the resampler.
    public func reconfigure(inputRate: Double) {
        guard inputRate != self.inputRate else { return }
        self.inputRate = inputRate
        left = StreamingResampler(inputRate: inputRate)
        right = StreamingResampler(inputRate: inputRate)
        reserve(inputFrames: Self.reservedInputFrames)
    }

    /// Ends the current stream: writes the resampler tail (the last
    /// `latencyMs` of audio, otherwise held back waiting for look-ahead) and
    /// resets the filters. Call when a clip or stream finishes. Returns the
    /// number of 3 kHz frames written.
    @discardableResult
    public func flush() -> Int {
        outL.removeAll(keepingCapacity: true)
        outR.removeAll(keepingCapacity: true)
        left.flush(into: &outL)
        right.flush(into: &outR)
        return writeInterleaved()
    }

    /// Filter delay in milliseconds.
    public var latencyMs: Double { left.latencyOutputSamples / 3.0 }

    /// Feeds one or two planar channels (`right` nil = mono, duplicated to
    /// both actuators). Returns the number of 3 kHz frames written.
    @discardableResult
    public func feed(left first: UnsafeBufferPointer<Float>, right second: UnsafeBufferPointer<Float>?) -> Int {
        if first.count > Self.reservedInputFrames { reserve(inputFrames: first.count) }
        outL.removeAll(keepingCapacity: true)
        outR.removeAll(keepingCapacity: true)
        left.process(first, into: &outL)
        right.process(second ?? first, into: &outR)
        return writeInterleaved()
    }

    /// Feeds planar channels (1 = mono, duplicated to both actuators; 2+ = first two used).
    /// Returns the number of 3 kHz frames written.
    @discardableResult
    public func feed(channels: [UnsafeBufferPointer<Float>]) -> Int {
        guard let first = channels.first else { return 0 }
        return feed(left: first, right: channels.count > 1 ? channels[1] : nil)
    }

    private func writeInterleaved() -> Int {
        let n = min(outL.count, outR.count)
        guard n > 0 else { return 0 }
        let written = outL.withUnsafeBufferPointer { l in
            outR.withUnsafeBufferPointer { r in
                mixer.stream.writeInterleaved(left: l.baseAddress!, right: r.baseAddress!, frames: n)
            }
        }
        if n > written { dropped.add(n - written, ordering: .relaxed) }
        return written
    }

    /// Feeds interleaved samples with `channelCount` channels (the first two
    /// are used; mono is duplicated). Returns the number of 3 kHz frames written.
    @discardableResult
    public func feed(interleaved samples: UnsafeBufferPointer<Float>, channelCount: Int) -> Int {
        let cc = max(channelCount, 1)
        let frames = samples.count / cc
        guard frames > 0 else { return 0 }
        if planarL.count < frames { planarL = [Float](repeating: 0, count: max(frames, Self.reservedInputFrames)) }
        if cc > 1, planarR.count < frames { planarR = [Float](repeating: 0, count: max(frames, Self.reservedInputFrames)) }
        return planarL.withUnsafeMutableBufferPointer { l in
            planarR.withUnsafeMutableBufferPointer { r in
                for f in 0..<frames {
                    l[f] = samples[f * cc]
                    if cc > 1 { r[f] = samples[f * cc + 1] }
                }
                let lp = UnsafeBufferPointer(rebasing: l[0..<frames])
                return feed(left: lp, right: cc > 1 ? UnsafeBufferPointer(rebasing: r[0..<frames]) : nil)
            }
        }
    }

    @discardableResult
    public func feed(interleaved samples: [Float], channelCount: Int) -> Int {
        samples.withUnsafeBufferPointer { feed(interleaved: $0, channelCount: channelCount) }
    }
}
