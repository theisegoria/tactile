# Haptic Preview (iPhone)

Plays Tactile patterns, Haptic Composer's baked clips and adaptive-trigger effects on a DualSense paired to an
iPhone, through Apple's GameController driver and Core Haptics. It hosts Haptic Composer's paired calibration trials
and sends answers, ratings and trigger sweeps back to the Mac. "Haptic Preview" is a working name.

Nothing here has been run on a phone or a controller. See [docs/DEVICE_CHECKS.md](docs/DEVICE_CHECKS.md).

## What it is not

Core Haptics plays transient and continuous events, not waveforms, and GameController cannot drive the player or
mute LEDs, the speaker, the microphone or audio-driven haptics. A game on the Mac uses Tactile's HID output, which
sends 3 kHz samples. So a clip that feels right on the phone is a reference, not proof of how it feels in a game.
The unofficial trigger modes (bow, galloping, machine, raw) cannot be previewed at all.

## Layout

| Path | Contents |
|---|---|
| `project.yml` | XcodeGen project: the app, unit tests and UI tests. iOS 27, iPhone only, bundle ID `dev.tactile.preview`, no team. |
| `Sources/` | The SwiftUI app. It holds screens and state only. |
| `../Sources/HapticPreviewKit/` | Clip loading, Core Haptics plans, trigger mapping, the calibration host, ratings and sweeps. |
| `../Sources/CompanionFormat/` | The capture bundle manifest and validator, the `.hapticreview` payloads and the calibration answer file. |
| `Fixtures/` | The replay fixture ([docs/FIXTURES.md](docs/FIXTURES.md)). |

The app reads every file through `TactileCore` and `TactileHaptics`, which now also build for iOS. Formats are
defined by [`docs/Formats.md`](../docs/Formats.md).

## Build and test

```sh
swift test --filter "CompanionFormatTests|HapticPreviewKitTests"   # logic, on macOS
cd iOS && xcodegen generate
xcodebuild -project HapticPreview.xcodeproj -scheme HapticPreview \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test
```

In the simulator the app runs on a stand-in controller that records what it is asked to do. To run on a phone, open
the project in Xcode, choose your own team and a device. The committed project has no team and signing off.

## Playback

- **Native:** `click` and `detent` become a transient (sharpness from the frequency on a log scale, 50 Hz = 0 and
  400 Hz = 1); `impact` a transient at full sharpness; `texture` a train of transients at its grain rate; `tone` a
  continuous event; `rumble` continuous events on the left and right handles at `left/255` and `right/255`.
- **Rendered:** the clip goes through Tactile's renderer to the 3 kHz signal the Mac would send. Each side becomes
  one continuous event with an intensity curve (RMS over 10 ms windows) and a sharpness curve (zero crossings over
  50 ms, on the same log scale). Sampled clips and `.s8` drives have only this mode.
- Trigger and lightbar events of a pattern are applied on a clock beside the haptics, as on the Mac.
- If the controller lists no separate handle localities, both sides play on its default locality and the screen
  says so.

## Triggers

Position `p` of 0–9 is sent as `p/9`, strength and amplitude `s` of 0–8 as `s/8` times the gain, and Tactile's
vibration frequency of 0–255 Hz as `f/255` (GameController's frequency argument is normalized). The gain starts at
25%, as Haptic Composer's Mac trial does, and is held for the whole of a calibration session. After each set call
the app reads the trigger's mode back and says so when it did not change.

## Files the app writes

**Calibration answer** (`answer-NN.json`), one per trial:

```json
{
  "answeredAt" : "2027-01-15T08:00:00Z",
  "choice" : "B",
  "controllerModel" : "DualSense Wireless Controller",
  "feltBoth" : true,
  "fidelity" : "faithful",
  "gain" : 0.25,
  "host" : { "app" : "haptic-preview", "mode" : "trigger" },
  "pairSHA256" : "…",
  "session" : "Practice",
  "trial" : 3
}
```

`choice` is `A`, `B`, `tie` or `skip`. `pairSHA256` is the digest Haptic Composer's session stores for a pair: for
`A.<ext>` then `B.<ext>`, the file name followed by the file's SHA-256 in hex, concatenated and hashed again.
`session` is the session folder's name as typed on the phone; the hash is what ties an answer to a session.
`fidelity` is `approximate` for `.s8` pairs, which the phone skips unless approximate trials are allowed, with the
reason in `skipReason`.

**Review bundle** (`.hapticreview`, type `io.github.theisegoria.hapticreview`): a capture bundle with
`manifest.json` and these payloads.

| Path | Role | Contents |
|---|---|---|
| `ratings.json` | `ratings` | Rating cards: clip name and SHA-256, mode, player, gains, controller, felt, strength 1–5, match 1–5, notes, time. |
| `sweeps/sweep-NN.json` | `trigger-sweep` | One trigger pull: side, effect, gain, designed resistance per zone, and samples of time, arm position, value and status. |
| `side-by-side.json` | `side-by-side` | Per clip: the Mac table row, the clip and `same`, `different` or `only one works`. |

The manifest's `studio` object holds the controller model, both gains, the counts and each clip's hash. Ratings are
notes for the owner, not calibration results.

## Not built yet

- The local link and **Play on iPhone** wait for the shared `CompanionLink` package. The phone's half that needs no
  network (`RemotePlayHandler`) is in place and tested.
- Haptic Composer's `calibrate answer --from-file` and `import-review` commands live in that repository.
