// Latency and jitter accounting for the haptics pump.

import Synchronization

/// A snapshot of pump statistics. Times are in microseconds.
public struct HapticsMetrics: Sendable, CustomStringConvertible {
    public var reportsBuilt: Int = 0
    public var reportsSent: Int = 0
    public var reportsDropped: Int = 0
    /// Ticks where the stream had fewer than 32 frames (filled with silence).
    public var underrunTicks: Int = 0
    public var underrunFrames: Int = 0
    /// Wake-up lateness relative to the ideal 10.667 ms grid.
    public var wakeLatenessMeanUs: Double = 0
    public var wakeLatenessP99Us: Double = 0
    public var wakeLatenessMaxUs: Double = 0
    /// Interval between successive ticks, and its standard deviation (jitter).
    public var tickIntervalMeanUs: Double = 0
    public var tickIntervalStdDevUs: Double = 0
    /// Time from building a report to its set-report call completing.
    public var sendLatencyMeanUs: Double = 0
    public var sendLatencyP99Us: Double = 0
    public var sendLatencyMaxUs: Double = 0
    /// CPU time consumed by the pump thread, as a percentage of one core.
    public var pumpCPUPercent: Double = 0
    /// Buffered stream audio at snapshot time, in milliseconds.
    public var bufferedMs: Double = 0

    /// All zero (e.g. for tests or a host's own bookkeeping).
    public init() {}

    public var description: String {
        func f(_ x: Double) -> String { String(format: "%.1f", x) }
        return """
        reports built=\(reportsBuilt) sent=\(reportsSent) dropped=\(reportsDropped)
        underruns ticks=\(underrunTicks) frames=\(underrunFrames)
        wake lateness µs mean=\(f(wakeLatenessMeanUs)) p99=\(f(wakeLatenessP99Us)) max=\(f(wakeLatenessMaxUs))
        tick interval µs mean=\(f(tickIntervalMeanUs)) σ=\(f(tickIntervalStdDevUs))
        send latency µs mean=\(f(sendLatencyMeanUs)) p99=\(f(sendLatencyP99Us)) max=\(f(sendLatencyMaxUs))
        pump CPU=\(f(pumpCPUPercent))% buffered=\(f(bufferedMs)) ms
        """
    }
}

/// Fixed-size reservoir of recent samples for percentile estimates.
struct Reservoir: Sendable {
    private var values: [Double]
    private var index = 0
    private var filled = 0
    private(set) var count = 0
    private(set) var sum = 0.0
    private(set) var sumSq = 0.0
    private(set) var max = 0.0

    init(size: Int = 2048) { values = [Double](repeating: 0, count: size) }

    mutating func add(_ v: Double) {
        values[index] = v
        index = (index + 1) % values.count
        filled = Swift.min(filled + 1, values.count)
        count += 1
        sum += v
        sumSq += v * v
        if v > max { max = v }
    }

    var mean: Double { count == 0 ? 0 : sum / Double(count) }
    var stdDev: Double {
        guard count > 1 else { return 0 }
        let m = mean
        return (Swift.max(0, sumSq / Double(count) - m * m)).squareRoot()
    }

    func percentile(_ p: Double) -> Double { Self.percentile(p, of: recentValues()) }

    /// A copy of the retained samples in a new buffer (so the owner's buffer
    /// stays uniquely referenced and its next `add` does not copy it).
    func recentValues() -> [Double] { Array(values[0..<filled]) }

    static func percentile(_ p: Double, of values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let i = Swift.min(sorted.count - 1, Int((p * Double(sorted.count - 1)).rounded()))
        return sorted[i]
    }
}

/// Pump statistics. The pump thread (`tick`, `droppedOnPump`) never blocks:
/// it records into its own buffer and merges it under a try-lock, so a
/// `snapshot()` on another thread can at most delay the merge by a tick.
/// `snapshot()` copies the samples under the lock and sorts them outside it.
final class MetricsRecorder: @unchecked Sendable {
    private struct State: Sendable {
        var m = HapticsMetrics()
        var lateness = Reservoir()
        var interval = Reservoir()
        var send = Reservoir()
    }
    private let state = Mutex(State())

    /// Pump thread only: ticks not yet merged (pre-reserved; bounded).
    private struct PumpPending {
        var lateness: [Double] = []
        var interval: [Double] = []
        var built = 0
        var dropped = 0
        var underrunTicks = 0
        var underrunFrames = 0
    }
    private static let pendingCapacity = 64
    private var pumpPending: PumpPending

    init() {
        var p = PumpPending()
        p.lateness.reserveCapacity(Self.pendingCapacity)
        p.interval.reserveCapacity(Self.pendingCapacity)
        pumpPending = p
    }

    /// Pump thread only.
    func tick(latenessUs: Double, intervalUs: Double?, underrunFrames: Int) {
        pumpPending.built += 1
        if pumpPending.lateness.count < Self.pendingCapacity { pumpPending.lateness.append(latenessUs) }
        if let i = intervalUs, pumpPending.interval.count < Self.pendingCapacity { pumpPending.interval.append(i) }
        if underrunFrames > 0 {
            pumpPending.underrunTicks += 1
            pumpPending.underrunFrames += underrunFrames
        }
        mergePumpPending()
    }

    /// Pump thread only: a report dropped before submission.
    func droppedOnPump() {
        pumpPending.dropped += 1
        mergePumpPending()
    }

    private func mergePumpPending() {
        let merged: Bool? = state.withLockIfAvailable { s in
            s.m.reportsBuilt += pumpPending.built
            s.m.reportsDropped += pumpPending.dropped
            s.m.underrunTicks += pumpPending.underrunTicks
            s.m.underrunFrames += pumpPending.underrunFrames
            for v in pumpPending.lateness { s.lateness.add(v) }
            for v in pumpPending.interval { s.interval.add(v) }
            return true
        }
        guard merged == true else { return }
        pumpPending.built = 0
        pumpPending.dropped = 0
        pumpPending.underrunTicks = 0
        pumpPending.underrunFrames = 0
        pumpPending.lateness.removeAll(keepingCapacity: true)
        pumpPending.interval.removeAll(keepingCapacity: true)
    }

    /// Send completion (any thread but the pump).
    func sent(latencyUs: Double) {
        state.withLock { s in
            s.m.reportsSent += 1
            s.send.add(latencyUs)
        }
    }

    /// Send completion failed (any thread but the pump).
    func dropped() { state.withLock { $0.m.reportsDropped += 1 } }

    func snapshot(cpuPercent: Double, bufferedMs: Double) -> HapticsMetrics {
        let (snap, lateness, send) = state.withLock { s in
            var m = s.m
            m.wakeLatenessMeanUs = s.lateness.mean
            m.wakeLatenessMaxUs = s.lateness.max
            m.tickIntervalMeanUs = s.interval.mean
            m.tickIntervalStdDevUs = s.interval.stdDev
            m.sendLatencyMeanUs = s.send.mean
            m.sendLatencyMaxUs = s.send.max
            return (m, s.lateness.recentValues(), s.send.recentValues())
        }
        var m = snap
        m.wakeLatenessP99Us = Reservoir.percentile(0.99, of: lateness)
        m.sendLatencyP99Us = Reservoir.percentile(0.99, of: send)
        m.pumpCPUPercent = cpuPercent
        m.bufferedMs = bufferedMs
        return m
    }

    /// Called by `HapticsPump.start` while no pump thread runs.
    func reset() {
        state.withLock { $0 = State() }
        pumpPending.built = 0
        pumpPending.dropped = 0
        pumpPending.underrunTicks = 0
        pumpPending.underrunFrames = 0
        pumpPending.lateness.removeAll(keepingCapacity: true)
        pumpPending.interval.removeAll(keepingCapacity: true)
    }
}
