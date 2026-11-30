// The haptics pump: a time-constrained thread that wakes on a fixed
// 10.667 ms grid (measured with mach_absolute_time), renders 32 frames from
// the mixer, frames them as report 0x32 and hands them to a sink.

import Darwin
import Foundation
import Synchronization
public import TactileCore

/// Receives finished 0x32 reports. `submit` is called on the pump thread and
/// must not block; hand the report off (e.g. to a queue) and return. Call
/// `completion` when the set-report finishes so send latency can be measured.
public protocol HapticsReportSink: AnyObject, Sendable {
    func submit(_ report: [UInt8], completion: @escaping @Sendable (_ success: Bool) -> Void)
}

public final class HapticsPump: @unchecked Sendable {
    public let mixer: HapticsMixer
    public let sink: any HapticsReportSink
    /// When true the pump keeps sending silent reports while idle; when false it
    /// stops sending after `idleReportsBeforeSleep` silent reports.
    public var sendWhileIdle: Bool {
        get { sendWhileIdleFlag.load(ordering: .relaxed) }
        set { sendWhileIdleFlag.store(newValue, ordering: .relaxed) }
    }

    /// Only touched by the pump thread; runs never overlap (see `stop`).
    private var builder: HapticsReportBuilder
    /// Builds 0x36 while a speaker source is attached; pump thread only.
    private var speakerBuilder: SpeakerAudioReportBuilder?
    private struct Speaker: @unchecked Sendable {
        var source: (any SpeakerPacketSource)?
        var framing: SpeakerAudioFraming?
        var generation: UInt64 = 0
    }
    private let speaker = Mutex(Speaker())
    /// `Speaker.generation`, readable without the lock, so the pump only
    /// takes it when the attachment changed.
    private let speakerGenerationPublished = Atomic<UInt64>(0)
    /// Pump thread only: the attachment as of `speakerGeneration`.
    private var speakerGeneration: UInt64 = 0
    private var speakerSource: (any SpeakerPacketSource)?
    /// Pump thread only: report buffers reused in rotation, one more than
    /// the in-flight limit, so a buffer the sink still holds is never
    /// written (Array copy-on-write would allocate instead of corrupting).
    private var reportBuffers: [[UInt8]] = []
    private var nextReportBuffer = 0
    private let speakerReports = Atomic<UInt64>(0)
    private let recorder = MetricsRecorder()
    private let sendWhileIdleFlag: Atomic<Bool>
    private let running = Atomic<Bool>(false)
    /// Identifies the current run. A pump thread keeps going only while this
    /// still equals the generation it was started with, so a thread that
    /// outlives its `stop()` can never resume after a later `start()`.
    private let generation = Atomic<UInt64>(0)
    private let inFlight = Atomic<Int>(0)
    private struct Control {
        var thread: Thread?
        /// Entered when a run starts, left when its thread exits.
        var exited: DispatchGroup?
        var restartRequested = false
    }
    private let control = Mutex(Control())
    private let timebase: mach_timebase_info_data_t
    private let periodTicks: UInt64
    private let idleReportsBeforeSleep = 8
    private let maxInFlight = 3
    private let cpuStart = Mutex<(wall: UInt64, cpu: UInt64)>((0, 0))

    public init(mixer: HapticsMixer, sink: any HapticsReportSink, framing: HapticsFraming = .documented,
                sendWhileIdle: Bool = false) {
        self.mixer = mixer
        self.sink = sink
        sendWhileIdleFlag = Atomic(sendWhileIdle)
        builder = HapticsReportBuilder(framing: framing)
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        timebase = tb
        let periodNs = HapticsFormat.reportPeriodSeconds * 1e9
        periodTicks = UInt64(periodNs * Double(tb.denom) / Double(tb.numer))
    }

    public var isRunning: Bool { running.load(ordering: .acquiring) }

    /// Attaches (or with nil, detaches) a speaker stream. While the source
    /// returns frames, each tick sends report 0x36 carrying the tick's
    /// haptics and one audio frame instead of report 0x32; otherwise 0x32 as
    /// before. Safe from any thread.
    public func setSpeaker(_ source: (any SpeakerPacketSource)?, framing: SpeakerAudioFraming?) {
        speaker.withLock { s in
            s.source = framing == nil ? nil : source
            s.framing = source == nil ? nil : framing
            s.generation &+= 1
            speakerGenerationPublished.store(s.generation, ordering: .releasing)
        }
    }

    /// Reports 0x36 built since the pump was created.
    public var speakerReportCount: UInt64 { speakerReports.load(ordering: .relaxed) }

    /// True while the pump is actually sending reports: it is running and has
    /// not gone quiet after `idleReportsBeforeSleep` silent reports. While this
    /// is false the voice coils receive no 0x32 traffic from this pump, so
    /// another writer (for example Core Haptics through GameController) is not
    /// overridden by it.
    public var isSending: Bool { running.load(ordering: .acquiring) && sending.load(ordering: .relaxed) }
    private let sending = Atomic<Bool>(false)

    /// Starts the pump thread. No-op while already running. Safe from any thread.
    public func start() {
        while true {
            let waitFor = control.withLock { c -> DispatchGroup? in
                guard !running.load(ordering: .acquiring) else { return nil }
                if let thread = c.thread {
                    if thread === Thread.current {
                        c.restartRequested = true
                        return nil
                    }
                    return c.exited
                }
                startLocked(&c)
                return nil
            }
            guard let waitFor else { return }
            // Never hold control while joining: stop may be called by submit.
            waitFor.wait()
        }
    }

    private func startLocked(_ c: inout Control) {
        running.store(true, ordering: .releasing)
        c.restartRequested = false
        let myGen = generation.add(1, ordering: .acquiringAndReleasing).newValue
        recorder.reset()
        cpuStart.withLock { $0 = (0, 0) }
        let exited = DispatchGroup()
        exited.enter()
        let t = Thread { [self] in
            run(generation: myGen)
            control.withLock { c in
                c.thread = nil
                c.exited = nil
                exited.leave()
                if c.restartRequested { startLocked(&c) }
            }
        }
        t.name = "Tactile.HapticsPump"
        t.qualityOfService = .userInteractive
        t.stackSize = 1 << 18
        c.thread = t
        c.exited = exited
        t.start()
    }

    /// Stops the pump and waits (at most about one period) until its thread has
    /// finished its last pass, so the mixer and sink are no longer touched once
    /// this returns. Safe from any thread; when called on the pump thread itself
    /// (e.g. from `submit`) it does not wait, and the thread exits after the
    /// current pass.
    public func stop() {
        let (exited, onPumpThread) = control.withLock { c -> (DispatchGroup?, Bool) in
            if running.load(ordering: .acquiring) {
                running.store(false, ordering: .releasing)
                generation.add(1, ordering: .acquiringAndReleasing)
            }
            c.restartRequested = false
            let onPump = c.thread.map { $0 === Thread.current } ?? false
            return (c.exited, onPump)
        }
        if let exited, !onPumpThread { exited.wait() }
    }

    public func metrics() -> HapticsMetrics {
        let (wall0, cpu0) = cpuStart.withLock { $0 }
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let wall = now > wall0 ? now - wall0 : 0
        let cpu = threadCPUNs.load(ordering: .relaxed)
        // Saturate: the pump publishes its CPU time only once per pass.
        let dc = cpu >= cpu0 ? cpu - cpu0 : 0
        let cpuPct = wall > 0 && wall0 > 0 ? Double(dc) / Double(wall) * 100 : 0
        let buffered = Double(mixer.stream.availableToRead / 2) / HapticsFormat.sampleRate * 1000
        return recorder.snapshot(cpuPercent: cpuPct, bufferedMs: buffered)
    }

    private let threadCPUNs = Atomic<UInt64>(0)

    private func toMicros(_ ticks: UInt64) -> Double {
        Double(ticks) * Double(timebase.numer) / Double(timebase.denom) / 1000
    }

    private func setRealtimePolicy() {
        // Time-constraint policy: ~1 ms of computation within each 10.67 ms period.
        let msToTicks = { (ms: Double) -> UInt32 in
            UInt32(ms * 1e6 * Double(self.timebase.denom) / Double(self.timebase.numer))
        }
        var policy = thread_time_constraint_policy_data_t(
            period: UInt32(periodTicks), computation: msToTicks(1.0), constraint: msToTicks(3.0), preemptible: 1)
        let count = mach_msg_type_number_t(MemoryLayout<thread_time_constraint_policy_data_t>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &policy) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                thread_policy_set(pthread_mach_thread_np(pthread_self()), thread_policy_flavor_t(THREAD_TIME_CONSTRAINT_POLICY), $0, count)
            }
        }
    }

    /// Pump thread only: the attached source's next frame, rebuilding the
    /// 0x36 builder when the attachment changed.
    private func nextSpeakerPacket() -> SpeakerPacket? {
        // The lock is taken only when the attachment changed (rare); a
        // contended try fails and is retried on the next tick.
        if speakerGenerationPublished.load(ordering: .acquiring) != speakerGeneration,
           let (source, framing, gen) = speaker.withLockIfAvailable({ ($0.source, $0.framing, $0.generation) }) {
            speakerGeneration = gen
            speakerSource = source
            speakerBuilder = framing.map { SpeakerAudioReportBuilder(framing: $0) }
        }
        guard let speakerSource, speakerBuilder != nil else { return nil }
        return speakerSource.nextPacket()
    }

    /// Pump thread only: builds report 0x32 into the next buffer of the
    /// rotation. In steady state (the sink has released the buffer by the
    /// time it comes round again) this allocates nothing.
    private func buildHapticsReport(_ samples: [Int8]) -> [UInt8] {
        if reportBuffers.isEmpty {
            reportBuffers = (0...maxInFlight).map { _ in [UInt8](repeating: 0, count: max(builder.framing.reportLength, 8)) }
        }
        let i = nextReportBuffer
        nextReportBuffer = (i + 1) % reportBuffers.count
        var report: [UInt8] = []
        swap(&report, &reportBuffers[i])  // move out: uniquely referenced unless the sink still holds it
        builder.build(samples: samples, into: &report)
        reportBuffers[i] = report
        return report
    }

    private func isCurrent(_ gen: UInt64) -> Bool { generation.load(ordering: .acquiring) == gen }

    private func run(generation myGen: UInt64) {
        setRealtimePolicy()
        sending.store(true, ordering: .relaxed)
        // Publish the CPU baseline before the start time so `metrics()` never
        // pairs a new start with a stale CPU reading.
        let cpu0 = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        threadCPUNs.store(cpu0, ordering: .relaxed)
        cpuStart.withLock { $0 = (clock_gettime_nsec_np(CLOCK_UPTIME_RAW), cpu0) }
        var samples = [Int8](repeating: 0, count: HapticsFormat.bytesPerReport)
        var deadline = mach_absolute_time() + periodTicks
        var lastWake: UInt64?
        var idleCount = 0
        while isCurrent(myGen) {
            mach_wait_until(deadline)
            // stop() may have been called while we slept: never render or send after it.
            guard isCurrent(myGen) else { break }
            let now = mach_absolute_time()
            let lateness = now > deadline ? toMicros(now - deadline) : 0
            let interval = lastWake.map { toMicros(now - $0) }
            lastWake = now

            let idle = mixer.isIdle
            let underrun = mixer.render(into: &samples)
            idleCount = idle ? idleCount + 1 : 0
            let audio = nextSpeakerPacket()
            let shouldSend = audio != nil || sendWhileIdle || idleCount <= idleReportsBeforeSleep
            sending.store(shouldSend, ordering: .relaxed)
            // Underruns are only meaningful while a stream is actually playing.
            recorder.tick(latenessUs: lateness, intervalUs: interval, underrunFrames: idle ? 0 : underrun)

            if shouldSend {
                if inFlight.load(ordering: .acquiring) >= maxInFlight {
                    recorder.droppedOnPump()  // never queue stale haptics behind a stalled link
                } else {
                    let report: [UInt8]
                    if let audio, var sb = speakerBuilder,
                       let r = try? sb.build(opusPacket: audio.opus, haptics: samples, destination: audio.destination) {
                        speakerBuilder = sb
                        speakerReports.add(1, ordering: .relaxed)
                        report = r
                    } else {
                        report = buildHapticsReport(samples)
                    }
                    let built = mach_absolute_time()
                    inFlight.add(1, ordering: .acquiringAndReleasing)
                    sink.submit(report) { [self] ok in
                        self.inFlight.subtract(1, ordering: .acquiringAndReleasing)
                        self.control.withLock { _ in
                            guard self.isCurrent(myGen) else { return }
                            let done = mach_absolute_time()
                            if ok {
                                self.recorder.sent(latencyUs: self.toMicros(done - built))
                            } else {
                                self.recorder.dropped()
                            }
                        }
                    }
                }
            }
            threadCPUNs.store(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID), ordering: .relaxed)
            // Advance on the fixed grid; if we fell more than a period behind,
            // resynchronise rather than bursting to catch up.
            deadline += periodTicks
            let after = mach_absolute_time()
            if after > deadline + periodTicks { deadline = after + periodTicks }
        }
    }
}
