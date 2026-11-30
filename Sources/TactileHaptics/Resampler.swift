// Streaming band-limited resampler (windowed-sinc interpolation) from any
// input rate to the controller's 3 kHz haptics rate. One instance per channel.
//
// Real-time safe: `process` neither allocates (once `out` has spare capacity)
// nor locks. The Blackman-windowed sinc is tabulated once per (radius, cutoff)
// at 256 points per zero crossing and shared between instances; each output
// sample is two strided dot products (vDSP_dotpr) over a contiguous history
// window, blended linearly between neighbouring table points. (Up to 0.4 every
// output evaluated three transcendental functions per tap: about 430 taps at
// 48 kHz.)

import Accelerate
import Foundation
import Synchronization

public struct StreamingResampler: Sendable {
    /// Sample rates the resampler accepts. Anything outside (including zero,
    /// negative, NaN and infinite rates) is replaced by the nearest bound, or by
    /// the output rate when not a number, so a bad rate can never trap, hang or
    /// allocate without bound.
    public static let supportedRates: ClosedRange<Double> = 1...768_000

    /// True if `rate` is a finite rate within `supportedRates`.
    public static func isSupported(rate: Double) -> Bool { supportedRates.contains(rate) }

    static func sanitize(_ rate: Double, fallback: Double) -> Double {
        if rate.isNaN { return fallback }
        return min(max(rate, supportedRates.lowerBound), supportedRates.upperBound)
    }

    /// The rates actually used, after clamping to `supportedRates`.
    public let inputRate: Double
    public let outputRate: Double
    /// Zero crossings of the sinc on each side (quality/cost trade-off).
    public let halfWidth: Int

    private let step: Double       // input samples per output sample
    private let radius: Int        // kernel radius in input samples
    private let kernel: KernelTable
    /// Input history, written twice (at `head` and `head + length`) so any
    /// window of up to `length` recent samples is contiguous.
    private var history: History
    private var head = 0           // next write index into the first copy
    private var written: Int64 = 0 // total input samples consumed
    private var nextOut: Double    // input-sample position of next output

    public init(inputRate: Double, outputRate: Double = 3000, halfWidth: Int = 12) {
        let outputRate = Self.sanitize(outputRate, fallback: 3000)
        let inputRate = Self.sanitize(inputRate, fallback: outputRate)
        let halfWidth = min(max(halfWidth, 1), 64)
        self.inputRate = inputRate
        self.outputRate = outputRate
        self.halfWidth = halfWidth
        step = inputRate / outputRate
        // Anti-aliasing: cut at 90% of the lower Nyquist.
        let cutoff = 0.45 * min(1.0, outputRate / inputRate)
        radius = max(1, Int((Double(halfWidth) / (2 * cutoff)).rounded(.up)))
        kernel = KernelTable.shared(radius: radius, cutoff: cutoff)
        history = History(length: 2 * radius + 2)
        // Output 0 is centred on input 0; it is emitted once `radius` samples of
        // look-ahead have arrived, which is the resampler's latency.
        nextOut = 0
    }

    /// Group delay introduced by the filter, in output samples.
    public var latencyOutputSamples: Double { Double(radius) / step }

    /// Feeds input samples and appends any produced output samples to `out`.
    /// Allocation-free while `out` has spare capacity (reserve it up front).
    public mutating func process(_ input: UnsafeBufferPointer<Float>, into out: inout [Float]) {
        if !isKnownUniquelyReferenced(&history) { history = history.copy() }
        for x in input {
            // A non-finite sample would poison every output whose window spans
            // it (and NaN would reach the quantizer); treat it as silence.
            push(x.isFinite ? x : 0, into: &out)
        }
    }

    public mutating func process(_ input: [Float], into out: inout [Float]) {
        input.withUnsafeBufferPointer { process($0, into: &out) }
    }

    /// Ends the stream: emits the outputs still waiting for look-ahead (the
    /// last `latencyOutputSamples`, with silence assumed after the final input)
    /// and resets the resampler so the next `process` starts a new stream.
    public mutating func flush(into out: inout [Float]) {
        if !isKnownUniquelyReferenced(&history) { history = history.copy() }
        if written > 0 {
            // `radius` zeros of look-ahead release exactly the outputs centred
            // on or before the last real input.
            for _ in 0..<radius { push(0, into: &out) }
        }
        history.zero()
        head = 0
        written = 0
        nextOut = 0
    }

    @inline(__always)
    private mutating func push(_ v: Float, into out: inout [Float]) {
        let length = history.length
        let storage = history.storage
        storage[head] = v
        storage[head + length] = v
        head = head + 1 == length ? 0 : head + 1
        written += 1
        // Produce every output whose kernel window is fully available.
        while nextOut + Double(radius) <= Double(written - 1) {
            out.append(emit(storage: storage, length: length))
            nextOut += step
        }
    }

    /// One output centred on `nextOut`: Σ x[k]·h(k − centre) over the
    /// 2·radius inputs around it.
    @inline(__always)
    private func emit(storage: UnsafeMutablePointer<Float>, length: Int) -> Float {
        let center = nextOut
        let base = Int64(center.rounded(.down))
        let first = base - Int64(radius) + 1  // oldest input in the window
        // Inputs before the stream are the zeros the history starts with: the
        // window (2·radius) never exceeds `length`, so nothing has wrapped yet.
        var start = Int(first % Int64(length))
        if start < 0 { start += length }
        // Table position of tap j is (j + 1 − frac)·density: the same
        // fractional part for every tap, hence one blend of two strided dots.
        let frac = center - Double(base)
        let p0 = (1 - frac) * Double(kernel.density)
        let i0 = Int(p0)
        let t = Float(p0 - Double(i0))
        let n = vDSP_Length(2 * radius)
        let stride = vDSP_Stride(kernel.density)
        var a: Float = 0, b: Float = 0
        vDSP_dotpr(storage + start, 1, kernel.values + i0, stride, &a, n)
        vDSP_dotpr(storage + start, 1, kernel.values + i0 + 1, stride, &b, n)
        return a + (b - a) * t
    }

    // MARK: Storage

    /// The doubled history ring. A class so copying the struct stays cheap;
    /// copied on write so value semantics hold.
    final class History: @unchecked Sendable {
        let length: Int
        let storage: UnsafeMutablePointer<Float>

        init(length: Int) {
            self.length = length
            storage = .allocate(capacity: 2 * length)
            storage.initialize(repeating: 0, count: 2 * length)
        }

        func copy() -> History {
            let h = History(length: length)
            h.storage.update(from: storage, count: 2 * length)
            return h
        }

        func zero() { storage.update(repeating: 0, count: 2 * length) }

        deinit { storage.deallocate() }
    }

    /// The windowed sinc h(x) for x in −radius…radius at `density` points per
    /// input sample (256 per zero crossing), zero padded at the end so the
    /// blend's second read stays in bounds. Immutable once built.
    final class KernelTable: @unchecked Sendable {
        let density: Int
        let values: UnsafeMutablePointer<Float>
        let count: Int

        private init(radius: Int, cutoff: Double) {
            density = max(1, Int((256 * 2 * cutoff).rounded(.up)))
            count = 2 * radius * density + density + 2
            values = .allocate(capacity: count)
            values.initialize(repeating: 0, count: count)
            let r = Double(radius)
            for i in 0...(2 * radius * density) {
                values[i] = Float(Self.kernel(Double(i) / Double(density) - r, radius: r, cutoff: cutoff))
            }
        }

        deinit { values.deallocate() }

        /// Blackman-windowed sinc with cutoff `cutoff` (cycles per input sample).
        static func kernel(_ x: Double, radius r: Double, cutoff: Double) -> Double {
            if abs(x) >= r { return 0 }
            let s = x == 0 ? 2 * cutoff : sin(2 * .pi * cutoff * x) / (.pi * x)
            let w = 0.42 + 0.5 * cos(.pi * x / r) + 0.08 * cos(2 * .pi * x / r)
            return s * w
        }

        private struct Key: Hashable { var radius: Int; var cutoff: Double }
        private static let cache = Mutex<[Key: KernelTable]>([:])

        /// The shared table for these parameters (built in `init`, never in `process`).
        static func shared(radius: Int, cutoff: Double) -> KernelTable {
            let key = Key(radius: radius, cutoff: cutoff)
            return cache.withLock { tables in
                if let t = tables[key] { return t }
                let t = KernelTable(radius: radius, cutoff: cutoff)
                if tables.count >= 32 { tables.removeAll() }  // a host cycling through rates must not grow it without bound
                tables[key] = t
                return t
            }
        }
    }
}
