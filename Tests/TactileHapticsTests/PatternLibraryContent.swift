// The authored content library shipped in Samples/Library: 33 patterns and
// three trigger documents, written by `PatternLibraryTests` when
// TACTILE_REGENERATE_SAMPLES=1 (review the diff). Every felt result is
// unverified on hardware; the numbers are authored, not measured.

import TactileCore
import TactileHaptics

// MARK: Builders

private struct Track {
    let id: String, name: String
    var events: [HapticPatternEvent] = []
    init(_ id: String, _ name: String) { self.id = id; self.name = name }
    mutating func add(_ t: Double, _ action: HapticPatternAction) {
        events.append(HapticPatternEvent(id: "\(id)\(events.count + 1)", time: t, action))
    }
    mutating func fx(_ t: Double, _ e: HapticEffect, _ side: HapticSide = .both) { add(t, .effect(e, side: side)) }
    mutating func rumble(_ t: Double, _ l: UInt8, _ r: UInt8, _ d: Double) { add(t, .rumble(Rumble(left: l, right: r), duration: d)) }
    mutating func trigger(_ t: Double, _ side: TriggerSide, _ spec: TriggerEffectSpec) { add(t, .trigger(side, spec)) }
    mutating func light(_ t: Double, _ r: UInt8, _ g: UInt8, _ b: UInt8, _ i: LightbarInterpolation = .step) {
        add(t, .lightbar(LightbarColor(red: r, green: g, blue: b), interpolation: i))
    }
    var built: HapticPatternTrack { HapticPatternTrack(id: id, name: name, events: events) }
}

private func pattern(_ name: String, _ tracks: Track...) -> HapticPattern {
    HapticPattern(name: name, tracks: tracks.filter { !$0.events.isEmpty }.map(\.built))
}

struct LibraryItem {
    let entry: HapticLibraryIndex.Entry
    let pattern: HapticPattern?
    let triggers: TriggerDocument?
}

private func item(_ id: String, _ title: String, _ category: String, _ tags: [String], _ summary: String, _ p: HapticPattern) -> LibraryItem {
    LibraryItem(entry: .init(id: id, title: title, category: category, kind: .pattern,
                             file: "\(category)/\(id).\(HapticPattern.fileExtension)", tags: tags, summary: summary),
                pattern: p, triggers: nil)
}

private func triggerItem(_ id: String, _ title: String, _ category: String, _ tags: [String], _ summary: String, _ d: TriggerDocument) -> LibraryItem {
    LibraryItem(entry: .init(id: id, title: title, category: category, kind: .trigger,
                             file: "\(category)/\(id).\(TriggerDocument.fileExtension)", tags: tags, summary: summary),
                pattern: nil, triggers: d)
}

// MARK: Content

enum PatternLibraryContent {
    static let name = "Tactile pattern library"

    static var items: [LibraryItem] { weapons + footsteps + vehicles + impacts + ui + environment }

    static var index: HapticLibraryIndex { HapticLibraryIndex(name: name, entries: items.map(\.entry)) }

    // MARK: Weapons

    static var weapons: [LibraryItem] {
        var out: [LibraryItem] = []
        do {
            var fx = Track("fx", "Effects"), m = Track("m", "Rumble"), t = Track("t", "Triggers")
            t.trigger(0, .right, .weapon(start: 2, end: 6, strength: 6))
            fx.fx(0.05, .click(intensity: 1, frequency: 260), .right)
            fx.fx(0.05, .impact(intensity: 0.8))
            m.rumble(0.05, 120, 200, 0.06)
            t.trigger(0.3, .right, .off)
            out.append(item("pistol", "Pistol shot", "weapons", ["gun", "shot", "semi-automatic"],
                            "A crisp break on R2 a third of the way down, a sharp click and a short kick.", pattern("Pistol shot", fx, m, t)))
        }
        do {
            var fx = Track("fx", "Effects"), m = Track("m", "Rumble"), t = Track("t", "Triggers")
            t.trigger(0, .right, .vibration(position: 3, amplitude: 6, frequency: 11))
            for k in 0..<8 {
                let time = 0.02 + Double(k) * 0.09
                fx.fx(time, .click(intensity: 0.9, frequency: 230), .right)
                m.rumble(time, 90, 170, 0.045)
            }
            t.trigger(0.75, .right, .off)
            out.append(item("rifle-burst", "Assault rifle burst", "weapons", ["gun", "automatic", "burst"],
                            "Eight rounds at about 660 per minute; R2 buzzes at the fire rate while held.", pattern("Assault rifle burst", fx, m, t)))
        }
        do {
            var fx = Track("fx", "Effects"), m = Track("m", "Rumble"), t = Track("t", "Triggers")
            t.trigger(0, .right, .weapon(start: 3, end: 7, strength: 8))
            fx.fx(0.06, .impact(intensity: 1))
            fx.fx(0.06, .tone(intensity: 0.7, frequency: 70, duration: 0.18))
            m.rumble(0.06, 255, 180, 0.12)
            m.rumble(0.18, 140, 60, 0.15)
            fx.fx(0.55, .detent(intensity: 0.7, frequency: 150), .left)
            fx.fx(0.68, .detent(intensity: 0.8, frequency: 130), .left)
            t.trigger(0.45, .right, .off)
            out.append(item("shotgun", "Shotgun blast and pump", "weapons", ["gun", "heavy", "pump"],
                            "A heavy, late break, a long low kick, then the pump action on the left grip.", pattern("Shotgun blast and pump", fx, m, t)))
        }
        do {
            var fx = Track("fx", "Effects"), t = Track("t", "Triggers")
            t.trigger(0, .left, .bow(start: 1, end: 6, strength: 6, snapForce: 8))
            fx.fx(0.1, .texture(intensity: 0.25, grainRate: 30, duration: 0.9), .left)
            fx.fx(1.05, .click(intensity: 1, frequency: 300), .left)
            fx.fx(1.05, .tone(intensity: 0.6, frequency: 110, duration: 0.12))
            t.trigger(1.3, .left, .off)
            out.append(item("bow", "Bow draw and release", "weapons", ["bow", "string", "draw"],
                            "L2 stiffens as the string draws, creaks under tension, then snaps on release.", pattern("Bow draw and release", fx, t)))
        }
        do {
            var fx = Track("fx", "Effects")
            fx.fx(0, .click(intensity: 0.6, frequency: 200), .left)
            fx.fx(0.12, .texture(intensity: 0.35, grainRate: 70, duration: 0.15), .left)
            fx.fx(0.45, .impact(intensity: 0.7), .left)
            fx.fx(0.7, .detent(intensity: 0.9, frequency: 180), .right)
            fx.fx(0.82, .click(intensity: 0.8, frequency: 240), .right)
            out.append(item("reload", "Magazine reload", "weapons", ["reload", "magazine"],
                            "Release, slide out, seat the new magazine with a thump, rack the slide.", pattern("Magazine reload", fx)))
        }
        do {
            var fx = Track("fx", "Effects"), t = Track("t", "Triggers")
            t.trigger(0, .right, .feedback(position: 4, strength: 2))
            fx.fx(0.04, .click(intensity: 0.45, frequency: 320), .right)
            t.trigger(0.25, .right, .off)
            out.append(item("dry-fire", "Dry fire", "weapons", ["empty", "click", "out of ammo"],
                            "An empty chamber: a soft wall on R2 and a thin, high click with no kick.", pattern("Dry fire", fx, t)))
        }
        do {
            var fx = Track("fx", "Effects"), m = Track("m", "Rumble"), t = Track("t", "Triggers")
            t.trigger(0, .right, .weapon(start: 5, end: 8, strength: 8))
            fx.fx(0.08, .impact(intensity: 1))
            fx.fx(0.08, .click(intensity: 1, frequency: 200), .right)
            m.rumble(0.08, 230, 230, 0.1)
            m.rumble(0.18, 90, 40, 0.3)
            fx.fx(0.9, .detent(intensity: 0.8, frequency: 140), .right)
            fx.fx(1.1, .detent(intensity: 0.9, frequency: 160), .right)
            t.trigger(0.5, .right, .off)
            out.append(item("sniper", "Sniper rifle and bolt", "weapons", ["gun", "bolt action", "heavy"],
                            "A deep, firm trigger break near the bottom, a big kick, then the bolt cycles.", pattern("Sniper rifle and bolt", fx, m, t)))
        }
        do {
            var fx = Track("fx", "Effects"), t = Track("t", "Triggers")
            t.trigger(0, .right, .machine(start: 1, end: 9, amplitudeA: 7, amplitudeB: 3, frequency: 16, period: 2))
            fx.fx(0, .click(intensity: 0.75, frequency: 250), .right)
            for k in 1..<12 { fx.fx(Double(k) * 0.0625, .click(intensity: 0.75, frequency: 250), .right) }
            t.trigger(0.78, .right, .off)
            out.append(item("smg", "SMG spray", "weapons", ["gun", "automatic", "fast"],
                            "A light, fast stream of clicks at 16 rounds a second with a machine buzz on R2.", pattern("SMG spray", fx, t)))
        }
        out.append(triggerItem("weapon-triggers", "Weapon triggers", "weapons", ["trigger", "gun", "bow"],
                               "Adaptive-trigger effects for the weapons above, to load by id.",
                               TriggerDocument(name: "Weapon triggers", effects: [
                                   TriggerDocumentEntry(id: "pistol", name: "Pistol", side: .right, spec: .weapon(start: 2, end: 6, strength: 6)),
                                   TriggerDocumentEntry(id: "rifle", name: "Automatic rifle", side: .right, spec: .vibration(position: 3, amplitude: 6, frequency: 11)),
                                   TriggerDocumentEntry(id: "shotgun", name: "Shotgun", side: .right, spec: .weapon(start: 3, end: 7, strength: 8)),
                                   TriggerDocumentEntry(id: "sniper", name: "Sniper rifle", side: .right, spec: .weapon(start: 5, end: 8, strength: 8),
                                                        notes: "Breaks near the bottom of the travel."),
                                   TriggerDocumentEntry(id: "smg", name: "SMG", side: .right, spec: .machine(start: 1, end: 9, amplitudeA: 7, amplitudeB: 3, frequency: 16, period: 2)),
                                   TriggerDocumentEntry(id: "bow", name: "Bow", side: .left, spec: .bow(start: 1, end: 6, strength: 6, snapForce: 8)),
                                   TriggerDocumentEntry(id: "dry-fire", name: "Dry fire", side: .right, spec: .feedback(position: 4, strength: 2)),
                               ])))
        return out
    }

    // MARK: Footsteps

    private static func steps(_ id: String, _ title: String, _ tags: [String], _ summary: String,
                              _ step: (inout Track, Double, HapticSide) -> Void) -> LibraryItem {
        var fx = Track("fx", "Effects")
        for k in 0..<4 { step(&fx, Double(k) * 0.5, k.isMultiple(of: 2) ? .left : .right) }
        return item(id, title, "footsteps", ["footsteps", "walk"] + tags, summary, pattern(title, fx))
    }

    static var footsteps: [LibraryItem] {
        [
            steps("concrete", "Footsteps on concrete", ["hard", "indoor"],
                  "Four walking steps alternating grips: a firm heel strike and a short, dry roll.") { t, time, side in
                t.fx(time, .impact(intensity: 0.45), side)
                t.fx(time + 0.08, .click(intensity: 0.3, frequency: 180), side)
            },
            steps("metal-grate", "Footsteps on a metal grate", ["metal", "ringing"],
                  "A bright clank with a ringing tail under each step.") { t, time, side in
                t.fx(time, .click(intensity: 0.7, frequency: 280), side)
                t.fx(time, .tone(intensity: 0.25, frequency: 240, duration: 0.15), side)
            },
            steps("gravel", "Footsteps on gravel", ["loose", "outdoor", "crunch"],
                  "A crunching grain texture under each step.") { t, time, side in
                t.fx(time, .texture(intensity: 0.5, grainRate: 90, duration: 0.18), side)
            },
            steps("wood", "Footsteps on wooden boards", ["wood", "creak", "indoor"],
                  "A hollow knock and a slow creak.") { t, time, side in
                t.fx(time, .impact(intensity: 0.4), side)
                t.fx(time + 0.06, .texture(intensity: 0.15, grainRate: 25, duration: 0.2), side)
            },
            steps("mud", "Footsteps in mud and water", ["wet", "splash", "outdoor"],
                  "A soft, low squelch with a smeared tail.") { t, time, side in
                t.fx(time, .tone(intensity: 0.35, frequency: 70, duration: 0.2), side)
                t.fx(time + 0.03, .texture(intensity: 0.2, grainRate: 40, duration: 0.25), side)
            },
        ]
    }

    // MARK: Vehicles

    static var vehicles: [LibraryItem] {
        var out: [LibraryItem] = []
        do {
            var fx = Track("fx", "Effects"), m = Track("m", "Rumble")
            m.rumble(0, 70, 20, 2)
            for k in 0..<16 { fx.fx(Double(k) * 0.125, .tone(intensity: 0.2, frequency: 55, duration: 0.05), .left) }
            out.append(item("engine-idle", "Engine idle", "vehicles", ["engine", "car", "loop"],
                            "Two seconds of a lumpy idle: a steady low rumble with a firing pulse at 8 Hz (loops cleanly).", pattern("Engine idle", fx, m)))
        }
        do {
            var m = Track("m", "Rumble"), t = Track("t", "Triggers")
            t.trigger(0, .right, .slopeFeedback(startPosition: 0, endPosition: 9, startStrength: 1, endStrength: 5))
            for k in 0..<12 {
                let level = UInt8(60 + k * 15)
                m.rumble(Double(k) * 0.1, level, UInt8(min(255, 20 + k * 18)), 0.1)
            }
            m.rumble(1.2, 80, 30, 0.4)
            t.trigger(1.6, .right, .off)
            out.append(item("engine-rev", "Engine rev", "vehicles", ["engine", "throttle", "car"],
                            "The rumble climbs as the revs rise for 1.2 s, then drops back; R2 firms up like a throttle spring.",
                            pattern("Engine rev", m, t)))
        }
        do {
            var fx = Track("fx", "Effects"), m = Track("m", "Rumble")
            m.rumble(0, 30, 0, 0.12)
            fx.fx(0.12, .detent(intensity: 1, frequency: 140))
            fx.fx(0.12, .impact(intensity: 0.5), .left)
            m.rumble(0.2, 90, 40, 0.3)
            out.append(item("gear-shift", "Gear shift", "vehicles", ["gearbox", "car", "shift"],
                            "The drive lifts, a solid detent as the gear engages, then the pull resumes.", pattern("Gear shift", fx, m)))
        }
        do {
            var fx = Track("fx", "Effects"), m = Track("m", "Rumble")
            fx.fx(0, .texture(intensity: 0.7, grainRate: 120, duration: 0.8))
            m.rumble(0, 60, 160, 0.8)
            out.append(item("tire-skid", "Tyre skid", "vehicles", ["tyres", "brake", "car"],
                            "A fine, fast grain on both grips with a high buzz on the light motor.", pattern("Tyre skid", fx, m)))
        }
        do {
            var fx = Track("fx", "Effects"), m = Track("m", "Rumble"), t = Track("t", "Triggers")
            t.trigger(0, .left, .slopeFeedback(startPosition: 1, endPosition: 8, startStrength: 2, endStrength: 8))
            fx.fx(0.3, .texture(intensity: 0.4, grainRate: 35, duration: 0.6), .left)
            m.rumble(0.3, 120, 40, 0.6)
            t.trigger(1, .left, .off)
            out.append(item("brake", "Hard braking", "vehicles", ["brake", "abs", "car"],
                            "L2 stiffens down its travel like a brake pedal; ABS chatter while the car slows.", pattern("Hard braking", fx, m, t)))
        }
        out.append(triggerItem("vehicle-triggers", "Vehicle pedals", "vehicles", ["trigger", "pedal", "car"],
                               "Brake and throttle resistance curves for driving.",
                               TriggerDocument(name: "Vehicle pedals", effects: [
                                   TriggerDocumentEntry(id: "brake", name: "Brake pedal", side: .left,
                                                        spec: .slopeFeedback(startPosition: 1, endPosition: 8, startStrength: 2, endStrength: 8)),
                                   TriggerDocumentEntry(id: "throttle", name: "Throttle", side: .right,
                                                        spec: .slopeFeedback(startPosition: 0, endPosition: 9, startStrength: 1, endStrength: 5)),
                                   TriggerDocumentEntry(id: "engine", name: "Engine vibration", side: .right,
                                                        spec: .vibration(position: 1, amplitude: 3, frequency: 30)),
                                   TriggerDocumentEntry(id: "gallop", name: "Horse gallop", side: .right,
                                                        spec: .galloping(start: 0, end: 9, firstFoot: 2, secondFoot: 4, frequency: 3),
                                                        notes: "Unofficial mode."),
                               ])))
        return out
    }

    // MARK: Impacts

    static var impacts: [LibraryItem] {
        var out: [LibraryItem] = []
        do {
            var fx = Track("fx", "Effects"), m = Track("m", "Rumble")
            fx.fx(0, .impact(intensity: 0.9), .right)
            m.rumble(0, 160, 120, 0.08)
            out.append(item("punch", "Punch landed", "impacts", ["melee", "hit", "body"],
                            "A dense, short hit on the right grip.", pattern("Punch landed", fx, m)))
        }
        do {
            var fx = Track("fx", "Effects"), m = Track("m", "Rumble")
            fx.fx(0, .impact(intensity: 1))
            m.rumble(0, 220, 80, 0.15)
            fx.fx(0.22, .impact(intensity: 0.4))
            fx.fx(0.4, .texture(intensity: 0.2, grainRate: 30, duration: 0.2))
            out.append(item("body-fall", "Body fall", "impacts", ["fall", "land", "heavy"],
                            "A heavy landing, a smaller bounce, then settling.", pattern("Body fall", fx, m)))
        }
        do {
            var fx = Track("fx", "Effects")
            fx.fx(0, .click(intensity: 1, frequency: 300))
            fx.fx(0, .tone(intensity: 0.5, frequency: 280, duration: 0.4))
            out.append(item("metal-hit", "Metal hit", "impacts", ["metal", "clang", "ring"],
                            "A bright strike that rings on for 0.4 s.", pattern("Metal hit", fx)))
        }
        do {
            var fx = Track("fx", "Effects")
            fx.fx(0, .impact(intensity: 0.8))
            fx.fx(0.02, .texture(intensity: 0.6, grainRate: 150, duration: 0.35))
            fx.fx(0.3, .click(intensity: 0.3, frequency: 320), .left)
            fx.fx(0.42, .click(intensity: 0.25, frequency: 300), .right)
            out.append(item("glass-break", "Glass break", "impacts", ["glass", "shatter"],
                            "A hit, a fast glittering shatter, then shards landing.", pattern("Glass break", fx)))
        }
        do {
            var fx = Track("fx", "Effects")
            fx.fx(0, .click(intensity: 1, frequency: 290))
            fx.fx(0.01, .texture(intensity: 0.4, grainRate: 110, duration: 0.25))
            out.append(item("sword-clash", "Sword clash", "impacts", ["melee", "blade", "metal"],
                            "Two blades meeting: a sharp click and a scraping grain.", pattern("Sword clash", fx)))
        }
        return out
    }

    // MARK: UI

    static var ui: [LibraryItem] {
        var out: [LibraryItem] = []
        do {
            var fx = Track("fx", "Effects")
            fx.fx(0, .click(intensity: 0.4, frequency: 250))
            out.append(item("ui-select", "Select", "ui", ["menu", "move", "focus"],
                            "A light tick when the focus moves.", pattern("Select", fx)))
        }
        do {
            var fx = Track("fx", "Effects"), l = Track("l", "Lightbar")
            fx.fx(0, .click(intensity: 0.7, frequency: 220))
            fx.fx(0.08, .click(intensity: 0.9, frequency: 280))
            l.light(0, 0, 200, 90)
            out.append(item("ui-confirm", "Confirm", "ui", ["menu", "accept", "success"],
                            "Two rising ticks and a green lightbar.", pattern("Confirm", fx, l)))
        }
        do {
            var fx = Track("fx", "Effects"), l = Track("l", "Lightbar")
            fx.fx(0, .tone(intensity: 0.6, frequency: 90, duration: 0.09))
            fx.fx(0.14, .tone(intensity: 0.6, frequency: 90, duration: 0.09))
            l.light(0, 255, 30, 0)
            out.append(item("ui-error", "Error", "ui", ["menu", "denied", "fail"],
                            "Two low buzzes and a red lightbar.", pattern("Error", fx, l)))
        }
        do {
            var fx = Track("fx", "Effects")
            fx.fx(0, .click(intensity: 0.6, frequency: 280))
            fx.fx(0.07, .click(intensity: 0.4, frequency: 200))
            out.append(item("ui-back", "Back", "ui", ["menu", "cancel"],
                            "Two falling ticks.", pattern("Back", fx)))
        }
        do {
            var fx = Track("fx", "Effects"), l = Track("l", "Lightbar")
            fx.fx(0, .tone(intensity: 0.35, frequency: 180, duration: 0.06))
            fx.fx(0.12, .tone(intensity: 0.35, frequency: 240, duration: 0.06))
            l.light(0, 0, 0, 0)
            l.light(0.2, 40, 120, 255, .linear)
            out.append(item("ui-notification", "Notification", "ui", ["alert", "message"],
                            "A gentle two-note pulse while the lightbar fades up to blue.", pattern("Notification", fx, l)))
        }
        return out
    }

    // MARK: Environment

    static var environment: [LibraryItem] {
        var out: [LibraryItem] = []
        do {
            var fx = Track("fx", "Effects")
            // Raindrops: a fixed pseudo-random scatter (LCG), both grips.
            var state: UInt32 = 2024
            for _ in 0..<40 {
                state = state &* 1_664_525 &+ 1_013_904_223
                let time = Double(state >> 8 & 0xFFFF) / 65_536 * 2
                state = state &* 1_664_525 &+ 1_013_904_223
                let side: HapticSide = state >> 31 == 0 ? .left : .right
                let intensity = Float(15 + Int(state >> 20 & 0x1F)) / 100
                fx.fx((time * 1000).rounded() / 1000, .click(intensity: intensity, frequency: 300), side)
            }
            fx.events.sort { $0.time < $1.time }
            out.append(item("rain", "Rain", "environment", ["weather", "loop", "ambient"],
                            "Two seconds of scattered raindrop ticks across both grips (loops).", pattern("Rain", fx)))
        }
        do {
            var fx = Track("fx", "Effects"), l = Track("l", "Lightbar")
            for k in 0..<3 {
                let beat = Double(k) * 0.85
                fx.fx(beat, .tone(intensity: 0.7, frequency: 55, duration: 0.07), .left)
                fx.fx(beat + 0.18, .tone(intensity: 0.45, frequency: 55, duration: 0.06), .left)
                l.light(beat, 200, 0, 0)
                l.light(beat + 0.5, 40, 0, 0, .linear)
            }
            out.append(item("heartbeat", "Heartbeat", "environment", ["heart", "tension", "loop"],
                            "Lub-dub at about 70 beats a minute on the left grip, with a red pulse.", pattern("Heartbeat", fx, l)))
        }
        do {
            var fx = Track("fx", "Effects"), m = Track("m", "Rumble"), l = Track("l", "Lightbar"), t = Track("t", "Triggers")
            fx.fx(0, .impact(intensity: 1))
            fx.fx(0, .tone(intensity: 0.9, frequency: 60, duration: 0.4))
            m.rumble(0, 255, 255, 0.2)
            m.rumble(0.2, 200, 120, 0.4)
            m.rumble(0.6, 110, 40, 0.6)
            m.rumble(1.2, 40, 0, 0.6)
            fx.fx(0.5, .texture(intensity: 0.3, grainRate: 45, duration: 1))
            t.trigger(0, .left, .vibration(position: 0, amplitude: 8, frequency: 25))
            t.trigger(0, .right, .vibration(position: 0, amplitude: 8, frequency: 25))
            t.trigger(0.5, .left, .off)
            t.trigger(0.5, .right, .off)
            l.light(0, 255, 160, 40)
            l.light(1.8, 20, 0, 0, .linear)
            out.append(item("explosion-near", "Explosion (near)", "environment", ["explosion", "blast", "heavy"],
                            "Everything at once: a full kick, both triggers shuddering, debris settling over 1.8 s.",
                            pattern("Explosion (near)", fx, m, t, l)))
        }
        do {
            var fx = Track("fx", "Effects"), m = Track("m", "Rumble")
            fx.fx(0.25, .tone(intensity: 0.35, frequency: 45, duration: 0.6))
            m.rumble(0.25, 110, 0, 0.3)
            m.rumble(0.55, 60, 0, 0.6)
            out.append(item("explosion-far", "Explosion (far)", "environment", ["explosion", "distant", "rumble"],
                            "A delayed, soft, low roll with no high end, as a distant blast arrives.", pattern("Explosion (far)", fx, m)))
        }
        do {
            var fx = Track("fx", "Effects"), m = Track("m", "Rumble")
            fx.fx(0, .click(intensity: 0.6, frequency: 320))
            fx.fx(0.15, .texture(intensity: 0.5, grainRate: 60, duration: 0.4))
            m.rumble(0.15, 180, 60, 0.4)
            m.rumble(0.55, 90, 20, 1.2)
            out.append(item("thunder", "Thunder", "environment", ["weather", "storm", "rumble"],
                            "A crack, a tearing roll and a long low grumble.", pattern("Thunder", fx, m)))
        }
        out.append(triggerItem("environment-triggers", "Environment triggers", "environment", ["trigger", "ambient"],
                               "Trigger textures for the world: a shudder, a pulse and a stuck lever.",
                               TriggerDocument(name: "Environment triggers", effects: [
                                   TriggerDocumentEntry(id: "shudder", name: "Blast shudder", spec: .vibration(position: 0, amplitude: 8, frequency: 25)),
                                   TriggerDocumentEntry(id: "heartbeat", name: "Heartbeat pulse",
                                                        spec: .multiplePositionVibration(frequency: 2, amplitudes: [3, 3, 3, 3, 3, 3, 3, 3, 3, 3])),
                                   TriggerDocumentEntry(id: "stuck-lever", name: "Stuck lever",
                                                        spec: .multiplePositionFeedback(strengths: [1, 1, 2, 3, 8, 8, 3, 2, 1, 1])),
                               ])))
        return out
    }
}
