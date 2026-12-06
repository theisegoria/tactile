// Audio-to-haptics authoring: offline analysis of a sound effect into an
// editable haptic pattern (and, for weapon-like transients, a proposed
// adaptive-trigger effect). Nothing here plays or opens a device; the same
// samples and settings always give the same analysis and proposal.
//
// What the analysis measures, every 5 ms:
// * level: RMS over the last 10 ms, relative to the loudest frame (0…1);
// * spectrum: centroid and the share of power below 200 Hz, from a
//   Hann-windowed 1024-point DFT (vDSP) centred on the frame.
// Onsets are rises in log energy (against the mean of the three frames
// before, with the floor clamped so a slow swell out of silence is not a
// hit), picked as local maxima at least `minimumOnsetGap` apart.
//
// How a proposal maps it (all editable afterwards):
// * onsets become clicks (bright) or impacts (thuds: dark or bass-heavy);
// * the envelope becomes rumble levels, split between the heavy (left) and
//   light (right) motors by the low-band share, or tone events;
// * the spectral centroid becomes the click/tone frequency, mapped
//   logarithmically from 80 Hz–8 kHz onto 60–320 Hz (the actuators' range);
// * sharp, strong transients propose a trigger effect: Weapon for single
//   shots (heavier for bass-heavy ones), Vibration at the fire rate for a
//   regular burst.

import Accelerate
public import Foundation
public import TactileCore

/// Settings for `AudioHapticAnalyzer` and the proposal built from it.
public struct AudioHapticSettings: Sendable, Hashable, Codable {
    /// How the sustained part of the sound is rendered.
    public enum BodyStyle: String, Sendable, Hashable, Codable, CaseIterable {
        /// Rumble levels on the heavy (left) and light (right) motors.
        case rumble
        /// Tone events whose intensity follows the envelope and whose
        /// frequency follows the spectral centroid.
        case tone
        /// Onsets only.
        case none
    }

    /// 0…1: higher finds quieter and softer onsets (default 0.5).
    public var sensitivity: Float
    /// Shortest time between two onsets, in seconds.
    public var minimumOnsetGap: Double
    /// Frames quieter than this, in dB below the loudest frame, are silence.
    public var noiseFloorDB: Float
    /// Envelope blocks per second for the body (rumble or tone events).
    public var bodyRate: Double
    public var bodyStyle: BodyStyle
    /// Gain on the body level (0…2).
    public var bodyGain: Float
    /// Gain on onset intensities (0…2).
    public var onsetGain: Float
    /// Centroid below which an onset is a thud (an impact) rather than a click.
    public var thudCentroidHz: Float
    /// Propose a trigger effect for weapon-like transients.
    public var proposeTrigger: Bool

    public init(sensitivity: Float = 0.5, minimumOnsetGap: Double = 0.06, noiseFloorDB: Float = 40,
                bodyRate: Double = 20, bodyStyle: BodyStyle = .rumble, bodyGain: Float = 1, onsetGain: Float = 1,
                thudCentroidHz: Float = 400, proposeTrigger: Bool = true) {
        self.sensitivity = sensitivity
        self.minimumOnsetGap = minimumOnsetGap
        self.noiseFloorDB = noiseFloorDB
        self.bodyRate = bodyRate
        self.bodyStyle = bodyStyle
        self.bodyGain = bodyGain
        self.onsetGain = onsetGain
        self.thudCentroidHz = thudCentroidHz
        self.proposeTrigger = proposeTrigger
    }

    /// The rise in dB over the preceding frames that counts as an onset.
    var onsetRiseDB: Float { 18 - 12 * min(max(sensitivity.isNaN ? 0.5 : sensitivity, 0), 1) }
}

/// The measured features of a sound (see `AudioHapticAnalyzer`).
public struct AudioHapticAnalysis: Sendable, Hashable {
    /// Frame spacing in seconds.
    public static let hop = 0.005
    /// Overview columns per second (min/max of the source for drawing).
    public static let overviewRate = 1000.0
    /// Longest sound analysed, in seconds; anything after is ignored.
    public static let maximumDuration = 120.0

    public struct Frame: Sendable, Hashable {
        public var time: Double
        /// RMS over the last 10 ms relative to the loudest frame, 0…1.
        public var level: Float
        /// Spectral centroid in Hz (0 for silence).
        public var centroidHz: Float
        /// Share of power below 200 Hz, 0…1.
        public var lowShare: Float
    }

    public struct Onset: Sendable, Hashable {
        public enum Kind: String, Sendable, Hashable, CaseIterable {
            /// Bright and short: a click.
            case click
            /// Dark or bass-heavy: an impact.
            case thud
        }
        public var time: Double
        /// Peak level after the onset relative to the loudest frame, 0…1.
        public var strength: Float
        /// Seconds from the onset to 90 % of its local peak (short = sharp).
        public var attack: Double
        public var centroidHz: Float
        public var lowShare: Float
        public var kind: Kind
        /// Short attack and strong: what a gunshot looks like.
        public var isWeaponLike: Bool { attack <= 0.015 && strength >= 0.35 }
    }

    public var settings: AudioHapticSettings
    /// Sample rate of the analysed audio.
    public var sourceSampleRate: Double
    /// Seconds analysed.
    public var duration: Double
    /// Peak absolute sample value of the mono mix.
    public var peakAmplitude: Float
    public var frames: [Frame]
    public var onsets: [Onset]
    /// Min and max of the mono mix per 1 ms column (for drawing the waveform).
    public var overviewMin: [Float]
    public var overviewMax: [Float]

    /// Min/max per bucket over `start…end` seconds (the whole sound by
    /// default), for drawing `bucketCount` columns.
    public func peaks(bucketCount: Int, from start: Double = 0, to end: Double? = nil) -> [(min: Float, max: Float)] {
        let n = overviewMin.count
        guard bucketCount > 0, n > 0 else { return [] }
        let a = max(0, start) * Self.overviewRate
        let b = max(a, min(Double(n), (end ?? duration) * Self.overviewRate))
        var out: [(min: Float, max: Float)] = []
        out.reserveCapacity(bucketCount)
        for k in 0..<bucketCount {
            let i0 = Int(a + (b - a) * Double(k) / Double(bucketCount))
            let i1 = max(i0 + 1, Int(a + (b - a) * Double(k + 1) / Double(bucketCount)))
            var lo: Float = 0, hi: Float = 0
            if i0 < n { for i in i0..<min(i1, n) { lo = min(lo, overviewMin[i]); hi = max(hi, overviewMax[i]) } }
            out.append((lo, hi))
        }
        return out
    }

    /// The frame nearest `time` (nil when there are no frames).
    public func frame(at time: Double) -> Frame? {
        guard !frames.isEmpty else { return nil }
        let i = Int((time / Self.hop).rounded())
        return frames[min(max(i, 0), frames.count - 1)]
    }
}

/// Analyses decoded audio for haptic authoring. Pure and deterministic.
public enum AudioHapticAnalyzer {
    public enum Failure: Error, Sendable, Equatable {
        case unreadable(String)
        case empty
    }

    /// Decodes a sound file (anything `AVAudioFile` reads: wav, caf, aiff, mp3,
    /// m4a) to planar float channels. Offline; opens no device.
    public static func decode(contentsOf url: URL) throws -> DecodedAudioClip {
        do {
            return try HapticPatternRenderer.fileClipLoader(relativeTo: nil)(HapticAudioClip(path: url.path))
        } catch let HapticPattern.Failure.unreadableClip(_, reason) {
            throw Failure.unreadable(reason)
        }
    }

    /// Decodes and analyses a sound file.
    public static func analyze(contentsOf url: URL, settings: AudioHapticSettings = .init()) throws -> AudioHapticAnalysis {
        let clip = try decode(contentsOf: url)
        guard clip.frameCount > 0 else { throw Failure.empty }
        return analyze(clip, settings: settings)
    }

    /// Analyses decoded audio (channels are averaged to mono).
    public static func analyze(_ clip: DecodedAudioClip, settings: AudioHapticSettings = .init()) -> AudioHapticAnalysis {
        let sr = clip.sampleRate > 0 && clip.sampleRate.isFinite ? clip.sampleRate : 48_000
        let mono = monoMix(clip, limit: Int(AudioHapticAnalysis.maximumDuration * sr))
        let count = mono.count
        let duration = Double(count) / sr
        let peak = mono.reduce(Float(0)) { max($0, abs($1)) }

        // Overview columns.
        let perColumn = sr / AudioHapticAnalysis.overviewRate
        let columns = Int((Double(count) / perColumn).rounded(.up))
        var oMin = [Float](repeating: 0, count: columns), oMax = [Float](repeating: 0, count: columns)
        for c in 0..<columns {
            let i0 = Int(Double(c) * perColumn), i1 = min(count, max(i0 + 1, Int(Double(c + 1) * perColumn)))
            var lo: Float = 0, hi: Float = 0
            for i in i0..<i1 { lo = min(lo, mono[i]); hi = max(hi, mono[i]) }
            oMin[c] = lo; oMax[c] = hi
        }

        // Frame levels: RMS over [i·H − H, i·H + H).
        let H = max(1, Int((sr * AudioHapticAnalysis.hop).rounded()))
        let frameCount = count == 0 ? 0 : count / H + 1
        var rms = [Float](repeating: 0, count: frameCount)
        for i in 0..<frameCount {
            let a = max(0, i * H - H), b = min(count, i * H + H)
            guard b > a else { continue }
            var sum: Double = 0
            for j in a..<b { sum += Double(mono[j]) * Double(mono[j]) }
            rms[i] = Float((sum / Double(2 * H)).squareRoot())
        }
        let maxRMS = rms.max() ?? 0

        // Spectral features.
        let n = 1024
        let spectra = spectralFeatures(mono, sampleRate: sr, hop: H, frames: frameCount, size: n)

        var frames: [AudioHapticAnalysis.Frame] = []
        frames.reserveCapacity(frameCount)
        for i in 0..<frameCount {
            let level = maxRMS > 0 ? rms[i] / maxRMS : 0
            frames.append(.init(time: Double(i) * AudioHapticAnalysis.hop, level: level,
                                centroidHz: level > 0 ? spectra.centroid[i] : 0, lowShare: level > 0 ? spectra.lowShare[i] : 0))
        }

        // Onsets.
        let floorDB = maxRMS > 0 ? 20 * log10(maxRMS) - max(0, settings.noiseFloorDB) : 0
        let energy = rms.map { r -> Float in r > 0 ? max(floorDB, 20 * log10(r)) : floorDB }
        var rise = [Float](repeating: 0, count: frameCount)
        for i in 0..<frameCount {
            let prior = (max(0, i - 3)..<i).map { energy[$0] }
            let reference = prior.isEmpty ? floorDB : prior.reduce(0, +) / Float(prior.count)
            rise[i] = max(0, energy[i] - reference)
        }
        let threshold = settings.onsetRiseDB
        let gapFrames = max(1, Int((max(0, settings.minimumOnsetGap) / AudioHapticAnalysis.hop).rounded()))
        var picked: [Int] = []
        for i in 0..<frameCount where rise[i] >= threshold && energy[i] > floorDB {
            let lo = max(0, i - 2), hi = min(frameCount - 1, i + 2)
            // Local maximum (first of equal neighbours wins).
            guard (lo...hi).allSatisfy({ $0 == i || rise[$0] < rise[i] || ($0 > i && rise[$0] == rise[i]) }) else { continue }
            if let last = picked.last, i - last < gapFrames {
                if rise[i] > rise[last] { picked[picked.count - 1] = i }
                continue
            }
            picked.append(i)
        }
        let searchFrames = Int((0.05 / AudioHapticAnalysis.hop).rounded())
        let onsets = picked.map { i -> AudioHapticAnalysis.Onset in
            // The local peak within 50 ms (or before the next onset).
            var p = i
            let limit = min(frameCount - 1, i + searchFrames)
            if i < limit { for j in (i + 1)...limit where rms[j] > rms[p] { p = j } }
            // Attack: from the onset to the first frame within 90 % of that peak.
            var reached = p
            for j in i...p where rms[j] >= 0.9 * rms[p] { reached = j; break }
            // Spectrum around the onset: the peak frame's.
            let centroid = spectra.centroid[p], low = spectra.lowShare[p]
            let kind: AudioHapticAnalysis.Onset.Kind = centroid < settings.thudCentroidHz || low > 0.5 ? .thud : .click
            return .init(time: Double(i) * AudioHapticAnalysis.hop, strength: maxRMS > 0 ? rms[p] / maxRMS : 0,
                         attack: Double(reached - i) * AudioHapticAnalysis.hop, centroidHz: centroid, lowShare: low, kind: kind)
        }

        return AudioHapticAnalysis(settings: settings, sourceSampleRate: sr, duration: duration, peakAmplitude: peak,
                                   frames: frames, onsets: onsets, overviewMin: oMin, overviewMax: oMax)
    }

    private static func monoMix(_ clip: DecodedAudioClip, limit: Int) -> [Float] {
        let channels = clip.channels.filter { !$0.isEmpty }
        guard let first = channels.first else { return [] }
        let count = min(limit, channels.map(\.count).min() ?? first.count)
        guard channels.count > 1 else { return Array(first.prefix(count)).map { $0.isFinite ? $0 : 0 } }
        var out = [Float](repeating: 0, count: count)
        let scale = 1 / Float(channels.count)
        for ch in channels { for i in 0..<count where ch[i].isFinite { out[i] += ch[i] * scale } }
        return out
    }

    /// Centroid and low-band share per frame from a Hann-windowed DFT centred on the frame.
    private static func spectralFeatures(_ x: [Float], sampleRate sr: Double, hop: Int, frames: Int, size n: Int)
        -> (centroid: [Float], lowShare: [Float]) {
        var centroid = [Float](repeating: 0, count: frames), low = [Float](repeating: 0, count: frames)
        guard frames > 0,
              let dft = try? vDSP.DiscreteFourierTransform(previous: nil, count: n, direction: .forward,
                                                           transformType: .complexComplex, ofType: Float.self) else {
            return (centroid, low)
        }
        let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: n, isHalfWindow: false)
        let zeros = [Float](repeating: 0, count: n)
        var input = [Float](repeating: 0, count: n)
        var outR = [Float](repeating: 0, count: n), outI = [Float](repeating: 0, count: n)
        let binHz = Float(sr) / Float(n)
        let top = min(n / 2, Int(16_000 / binHz))
        let lowBins = Int(200 / binHz)
        for f in 0..<frames {
            let start = f * hop - n / 2
            var any = false
            for k in 0..<n {
                let j = start + k
                let v = j >= 0 && j < x.count ? x[j] * window[k] : 0
                input[k] = v
                if v != 0 { any = true }
            }
            guard any else { continue }
            dft.transform(inputReal: input, inputImaginary: zeros, outputReal: &outR, outputImaginary: &outI)
            var total: Float = 0, weighted: Float = 0, lowPower: Float = 0
            for k in 1...max(1, top) {
                let p = outR[k] * outR[k] + outI[k] * outI[k]
                total += p
                weighted += p * Float(k) * binHz
                if k <= lowBins { lowPower += p }
            }
            if total > 0 {
                centroid[f] = weighted / total
                low[f] = lowPower / total
            }
        }
        return (centroid, low)
    }

    /// The haptic frequency for a spectral centroid: 80 Hz–8 kHz mapped
    /// logarithmically onto 60–320 Hz, rounded to 5 Hz.
    public static func hapticFrequency(forCentroid hz: Float) -> Float {
        let c = max(80, min(8_000, hz.isFinite ? hz : 80))
        let t = log(c / 80) / log(Float(100))
        let f = 60 * pow(320 / Float(60), t)
        return (f / 5).rounded() * 5
    }
}

// MARK: Proposal

extension AudioHapticAnalysis {
    /// Track ids in a proposed pattern.
    public enum ProposalTrack: String, Sendable, CaseIterable {
        case onsets, body, triggers
    }

    /// The proposed trigger effect, if the sound has weapon-like transients
    /// and `settings.proposeTrigger` is on.
    public func proposedTrigger(id: String = "proposed", name: String? = nil, side: TriggerSide = .right) -> TriggerDocumentEntry? {
        guard settings.proposeTrigger else { return nil }
        let sharp = onsets.filter(\.isWeaponLike)
        guard let strongest = sharp.max(by: { ($0.strength, -$0.time) < ($1.strength, -$1.time) }) else { return nil }
        if sharp.count >= 3 {
            let gaps = zip(sharp.dropFirst(), sharp).map { $0.time - $1.time }
            let mean = gaps.reduce(0, +) / Double(gaps.count)
            let spread = (gaps.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(gaps.count)).squareRoot()
            if mean > 0, mean < 0.3, spread / mean < 0.25 {
                let rate = Int((1 / mean).rounded())
                let amplitude = max(1, min(8, Int((strongest.strength * 8).rounded())))
                return TriggerDocumentEntry(id: id, name: name ?? "Automatic fire", side: side,
                                            spec: .vibration(position: 2, amplitude: amplitude, frequency: max(1, min(40, rate))),
                                            notes: "Proposed from \(sharp.count) regular transients, \(rate) per second.")
            }
        }
        if strongest.lowShare > 0.45 || strongest.kind == .thud && strongest.strength > 0.8 {
            return TriggerDocumentEntry(id: id, name: name ?? "Heavy shot", side: side, spec: .weapon(start: 3, end: 7, strength: 8),
                                        notes: "Proposed from a sharp, bass-heavy transient.")
        }
        let strength = max(1, min(8, Int((strongest.strength * 8).rounded())))
        let end = max(3, min(8, 4 + Int((strongest.strength * 3).rounded())))
        return TriggerDocumentEntry(id: id, name: name ?? "Shot", side: side, spec: .weapon(start: 2, end: end, strength: strength),
                                    notes: "Proposed from a sharp transient (attack \(Int((strongest.attack * 1000).rounded())) ms).")
    }

    /// An editable haptic pattern: onsets as clicks and impacts, the body as
    /// rumble or tones, and (when proposed) the trigger effect held from just
    /// before the first sharp transient until just after the last.
    public func proposedPattern(name: String = "Proposed") -> HapticPattern {
        var tracks: [HapticPatternTrack] = []

        let gain = max(0, min(2, settings.onsetGain.isFinite ? settings.onsetGain : 1))
        let onsetEvents = onsets.enumerated().map { k, o -> HapticPatternEvent in
            let intensity = Self.quantize(min(1, o.strength * gain))
            let effect: HapticEffect = o.kind == .thud
                ? .impact(intensity: intensity)
                : .click(intensity: intensity, frequency: AudioHapticAnalyzer.hapticFrequency(forCentroid: o.centroidHz))
            return HapticPatternEvent(id: "onset-\(k)", time: Self.round(o.time), .effect(effect, side: .both))
        }
        tracks.append(HapticPatternTrack(id: ProposalTrack.onsets.rawValue, name: "Onsets", events: onsetEvents))

        let body = bodyEvents()
        if settings.bodyStyle != .none {
            tracks.append(HapticPatternTrack(id: ProposalTrack.body.rawValue, name: settings.bodyStyle == .rumble ? "Rumble" : "Body", events: body))
        }

        if let trigger = proposedTrigger() {
            let sharp = onsets.filter(\.isWeaponLike)
            let first = max(0, (sharp.first?.time ?? 0) - 0.05)
            let last = min(HapticPattern.maximumDuration, (sharp.last?.time ?? 0) + 0.15)
            let side = trigger.side ?? .right
            tracks.append(HapticPatternTrack(id: ProposalTrack.triggers.rawValue, name: "Triggers", events: [
                HapticPatternEvent(id: "trigger-on", time: Self.round(first), .trigger(side, trigger.spec)),
                HapticPatternEvent(id: "trigger-off", time: Self.round(last), .trigger(side, .off)),
            ]))
        }
        return HapticPattern(name: name, tracks: tracks)
    }

    private func bodyEvents() -> [HapticPatternEvent] {
        guard settings.bodyStyle != .none, !frames.isEmpty else { return [] }
        let rate = max(2, min(100, settings.bodyRate.isFinite ? settings.bodyRate : 20))
        let block = 1 / rate
        let perBlock = max(1, Int((block / Self.hop).rounded()))
        let gain = max(0, min(2, settings.bodyGain.isFinite ? settings.bodyGain : 1))
        let gate = pow(10, -max(0, settings.noiseFloorDB) / 20)
        struct Segment { var start: Double; var end: Double; var a: Int; var b: Int }
        var segments: [Segment] = []
        var i = 0
        while i < frames.count {
            let slice = frames[i..<min(frames.count, i + perBlock)]
            let level = slice.map(\.level).reduce(0, +) / Float(slice.count)
            let weight = slice.map(\.level).reduce(0, +)
            let low = weight > 0 ? zip(slice.map(\.lowShare), slice.map(\.level)).map(*).reduce(0, +) / weight : 0
            let centroid = weight > 0 ? zip(slice.map(\.centroidHz), slice.map(\.level)).map(*).reduce(0, +) / weight : 0
            let t0 = slice.first!.time, t1 = t0 + Double(slice.count) * Self.hop
            var a = 0, b = 0
            if level > gate {
                let v = min(1, pow(level, 0.7) * gain)
                switch settings.bodyStyle {
                case .rumble:
                    a = Self.quantizeByte(v * (0.35 + 0.65 * low) * 255)
                    b = Self.quantizeByte(v * (0.35 + 0.65 * (1 - low)) * 255)
                case .tone:
                    a = Int((v * 20).rounded())  // intensity in twentieths
                    b = Int(AudioHapticAnalyzer.hapticFrequency(forCentroid: centroid))
                case .none: break
                }
            }
            if a == 0 && (settings.bodyStyle == .tone || b == 0) {
                // silence: no segment
            } else if var last = segments.last, abs(last.end - t0) < 1e-9, last.a == a, last.b == b {
                last.end = t1
                segments[segments.count - 1] = last
            } else {
                segments.append(Segment(start: t0, end: t1, a: a, b: b))
            }
            i += perBlock
        }
        return segments.enumerated().map { k, s in
            let time = Self.round(s.start), duration = Self.round(s.end - s.start)
            switch settings.bodyStyle {
            case .tone:
                return HapticPatternEvent(id: "body-\(k)", time: time,
                                          .effect(.tone(intensity: Float(s.a) / 20, frequency: Float(s.b), duration: duration), side: .both))
            default:
                return HapticPatternEvent(id: "body-\(k)", time: time,
                                          .rumble(Rumble(left: UInt8(clamping: s.a), right: UInt8(clamping: s.b)), duration: duration))
            }
        }
    }

    /// Times to the millisecond, so a proposal saves with short numbers.
    static func round(_ t: Double) -> Double { (t * 1000).rounded() / 1000 }
    /// Intensities to hundredths.
    static func quantize(_ v: Float) -> Float { (max(0, min(1, v)) * 100).rounded() / 100 }
    /// Rumble bytes to multiples of 8 (fewer, longer events).
    static func quantizeByte(_ v: Float) -> Int { min(255, Int((max(0, v) / 8).rounded()) * 8) }
}
