// Turning a clip into Core Haptics events, two ways.
//
// Native: each pattern event becomes a transient or continuous event.
// Rendered: the pattern goes through Tactile's own renderer to the 3 kHz
// signal the Mac would send, and each side becomes one continuous event whose
// intensity follows a 10 ms RMS envelope and whose sharpness follows a
// zero-crossing estimate of the frequency.
//
// Core Haptics plays events, not waveforms, so neither mode reproduces the
// signal a game sends through Tactile; the rendered mode only narrows the gap.

import Foundation
public import TactileCore
public import TactileHaptics

public enum HapticPlanner {
    /// Sharpness scale ends: 50 Hz maps to 0 and 400 Hz to 1, on a log scale.
    public static let sharpnessLowHz: Float = 50
    public static let sharpnessHighHz: Float = 400
    /// The carrier of Tactile's texture grains (`Effects.swift`), used for their sharpness.
    static let textureGrainHz: Float = 200
    /// Envelope window of the rendered mode, in seconds.
    public static let envelopeWindow: Double = 0.010
    /// Most events one plan holds; a longer clip is cut and says so.
    public static let maximumEvents = 4096
    /// Envelope windows the frequency estimate spans (50 ms).
    static let frequencyWindows = 5
    /// Below this RMS a window is silence and keeps the previous sharpness.
    static let silence: Float = 1e-4

    /// Sharpness for a frequency in Hz.
    public static func sharpness(forFrequency hz: Float) -> Float {
        guard hz.isFinite, hz > 0 else { return 0 }
        let value = Float(log(Double(hz / sharpnessLowHz)) / log(Double(sharpnessHighHz / sharpnessLowHz)))
        return min(max(value, 0), 1)
    }

    private static func unit(_ value: Float) -> Float { value.isNaN ? 0 : min(max(value, 0), 1) }

    // MARK: Native

    /// Maps each haptic event of `pattern` to Core Haptics events. Trigger and
    /// light changes are not part of the plan; see `PreviewPlayer`.
    public static func native(_ pattern: HapticPattern, gain: Float = 1) -> HapticPlan {
        let g = unit(gain)
        var left: [HapticPlanEvent] = []
        var right: [HapticPlanEvent] = []
        var combined: [HapticPlanEvent] = []
        var notes: [String] = []
        var rumbles: [(time: Double, rumble: Rumble, duration: Double)] = []
        var truncated = false
        var end = 0.0

        func add(_ event: HapticPlanEvent, _ side: HapticSide) {
            guard combined.count < maximumEvents else { truncated = true; return }
            if side != .right { left.append(event) }
            if side != .left { right.append(event) }
            combined.append(event)
            end = max(end, event.time + event.duration)
        }

        for track in pattern.tracks where !track.isMuted {
            for event in track.events {
                guard event.time.isFinite, event.time >= 0, event.time <= HapticPattern.maximumDuration else { continue }
                let remaining = HapticPattern.maximumDuration - event.time
                switch event.action {
                case let .effect(effect, side):
                    switch effect {
                    case let .click(intensity, frequency), let .detent(intensity, frequency):
                        add(HapticPlanEvent(kind: .transient, time: event.time, intensity: unit(intensity) * g,
                                            sharpness: sharpness(forFrequency: frequency)), side)
                    case let .impact(intensity):
                        add(HapticPlanEvent(kind: .transient, time: event.time, intensity: unit(intensity) * g, sharpness: 1), side)
                    case let .texture(intensity, grainRate, duration):
                        let rate = Double(grainRate.isNaN ? 1 : max(grainRate, 1))
                        let length = duration.isNaN ? 0 : min(max(duration, 0), remaining)
                        var grain = 0
                        while Double(grain) / rate < length, !truncated {
                            add(HapticPlanEvent(kind: .transient, time: event.time + Double(grain) / rate,
                                                intensity: unit(intensity) * g,
                                                sharpness: sharpness(forFrequency: textureGrainHz)), side)
                            grain += 1
                        }
                    case let .tone(intensity, frequency, duration):
                        let length = duration.isNaN ? 0 : min(max(duration, 0), remaining)
                        guard length > 0 else { continue }
                        add(HapticPlanEvent(kind: .continuous, time: event.time, duration: length,
                                            intensity: unit(intensity) * g,
                                            sharpness: sharpness(forFrequency: frequency)), side)
                    }
                case let .rumble(rumble, duration):
                    rumbles.append((event.time, rumble, duration))
                case .audio:
                    notes.append("An audio clip is skipped in native mode; use rendered mode to play it.")
                case .trigger, .lightbar:
                    break
                }
            }
        }

        // Rumble: each event lasts for its duration, or until the next rumble
        // event when the duration is 0, as Tactile's renderer does.
        let ordered = rumbles.enumerated().sorted { ($0.element.time, $0.offset) < ($1.element.time, $1.offset) }.map(\.element)
        for (index, item) in ordered.enumerated() {
            let next = index + 1 < ordered.count ? ordered[index + 1].time : max(end, item.time)
            var stop = next
            if item.duration > 0, item.duration.isFinite { stop = min(stop, item.time + item.duration) }
            let length = stop - item.time
            guard length > 0, item.rumble != .off, combined.count < maximumEvents else { continue }
            let l = HapticPlanEvent(kind: .continuous, time: item.time, duration: length,
                                    intensity: Float(item.rumble.left) / 255 * g,
                                    sharpness: sharpness(forFrequency: HapticsMixer.rumbleLeftHz))
            let r = HapticPlanEvent(kind: .continuous, time: item.time, duration: length,
                                    intensity: Float(item.rumble.right) / 255 * g,
                                    sharpness: sharpness(forFrequency: HapticsMixer.rumbleRightHz))
            if l.intensity > 0 { left.append(l) }
            if r.intensity > 0 { right.append(r) }
            combined.append(l.intensity >= r.intensity ? l : r)
            end = max(end, stop)
        }

        if truncated { notes.append("The clip has more than \(maximumEvents) events; the rest are not played.") }
        func sorted(_ events: [HapticPlanEvent]) -> [HapticPlanEvent] {
            events.enumerated().sorted { ($0.element.time, $0.offset) < ($1.element.time, $1.offset) }.map(\.element)
        }
        return HapticPlan(mode: .native, left: HapticSidePlan(events: sorted(left)), right: HapticSidePlan(events: sorted(right)),
                          combined: HapticSidePlan(events: sorted(combined)), duration: end,
                          notes: Array(Set(notes)).sorted())
    }

    // MARK: Rendered

    /// One envelope window of a rendered signal.
    public struct EnvelopePoint: Sendable, Hashable {
        /// Start of the window, seconds.
        public var time: Double
        /// RMS of the window, 0…1.
        public var rms: Float
        /// Zero crossings per second halved: an estimate of the frequency in Hz.
        public var frequency: Float
    }

    /// The RMS envelope of one channel in `envelopeWindow` steps, with a
    /// frequency estimate from the zero crossings in the `frequencyWindows`
    /// windows around each step (one 10 ms window alone would only resolve
    /// 50 Hz steps).
    public static func envelope(_ samples: [Float], sampleRate: Double = HapticsFormat.sampleRate) -> [EnvelopePoint] {
        let window = max(1, Int((envelopeWindow * sampleRate).rounded()))
        guard !samples.isEmpty else { return [] }
        var rms: [Float] = [], crossings: [Int] = [], lengths: [Int] = []
        var start = 0
        while start < samples.count {
            let stop = min(samples.count, start + window)
            var sum: Float = 0
            var count = 0
            for i in start..<stop {
                let x = samples[i]
                sum += x * x
                if i > 0, (samples[i - 1] < 0) != (x < 0) { count += 1 }
            }
            rms.append((sum / Float(stop - start)).squareRoot())
            crossings.append(count)
            lengths.append(stop - start)
            start = stop
        }
        let reach = frequencyWindows / 2
        return rms.indices.map { index in
            let lo = max(0, index - reach), hi = min(rms.count - 1, index + reach)
            let total = crossings[lo...hi].reduce(0, +)
            let seconds = Double(lengths[lo...hi].reduce(0, +)) / sampleRate
            return EnvelopePoint(time: Double(index * window) / sampleRate, rms: rms[index],
                                 frequency: Float(Double(total) / (2 * seconds)))
        }
    }

    /// One side of a rendered plan: a continuous event over the whole signal,
    /// with an intensity curve (the RMS envelope times `gain`) and a sharpness
    /// curve. A silent side has no events.
    public static func renderedSide(_ samples: [Float], sampleRate: Double = HapticsFormat.sampleRate, gain: Float = 1) -> HapticSidePlan {
        let points = envelope(samples, sampleRate: sampleRate)
        guard points.contains(where: { $0.rms > silence }) else { return HapticSidePlan() }
        let g = unit(gain)
        var intensity: [HapticPlanCurve.Point] = []
        var sharp: [HapticPlanCurve.Point] = []
        var lastSharpness = sharpness(forFrequency: points.first(where: { $0.rms > silence })?.frequency ?? 0)
        for point in points {
            if point.rms > silence { lastSharpness = sharpness(forFrequency: point.frequency) }
            intensity.append(.init(time: point.time, value: unit(point.rms) * g))
            sharp.append(.init(time: point.time, value: lastSharpness))
        }
        let duration = Double(samples.count) / sampleRate
        intensity.append(.init(time: duration, value: 0))
        sharp.append(.init(time: duration, value: lastSharpness))
        let event = HapticPlanEvent(kind: .continuous, time: 0, duration: duration, intensity: 1, sharpness: 0)
        return HapticSidePlan(events: [event], curves: [
            HapticPlanCurve(parameter: .intensity, points: intensity),
            HapticPlanCurve(parameter: .sharpness, points: sharp),
        ])
    }

    /// A plan that follows `preview`, Tactile's rendered signal.
    public static func rendered(_ preview: HapticPreview, gain: Float = 1) -> HapticPlan {
        let frames = preview.frameCount
        let left = Array(preview.left.prefix(frames)), right = Array(preview.right.prefix(frames))
        // Without separate handles the stronger side wins sample by sample.
        var mixed = [Float](repeating: 0, count: frames)
        for i in 0..<frames { mixed[i] = abs(left[i]) >= abs(right[i]) ? left[i] : right[i] }
        return HapticPlan(mode: .rendered,
                          left: renderedSide(left, sampleRate: preview.sampleRate, gain: gain),
                          right: renderedSide(right, sampleRate: preview.sampleRate, gain: gain),
                          combined: renderedSide(mixed, sampleRate: preview.sampleRate, gain: gain),
                          duration: preview.duration)
    }

    /// The plan for a loaded clip in `mode`.
    public static func plan(for clip: LoadedClip, mode: PlaybackMode, gain: Float = 1) throws -> HapticPlan {
        guard clip.playbackModes.contains(mode) else {
            throw ClipLoadError(file: clip.url.lastPathComponent, message: "this clip cannot play in \(mode.rawValue) mode")
        }
        switch (clip.content, mode) {
        case let (.pattern(pattern, _), .native):
            return native(pattern, gain: gain)
        default:
            return rendered(try ClipLoader.render(clip), gain: gain)
        }
    }
}
