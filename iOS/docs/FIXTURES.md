# Haptic Preview fixtures

The app has no controller in the simulator or in the test sandbox, so its capture layer has a replay source that
feeds recorded values through the same code as the live one.

| Layer | Live | Replay |
|---|---|---|
| Output | `LiveControllerOutput` (GameController, Core Haptics) | `RecordingControllerOutput`, which logs every call with a timestamp |
| Trigger input | `LiveTriggerSweepSource` (the trigger's value-changed handler) | `ReplayTriggerSweepSource`, which emits a recorded sweep at its own timestamps |

The app uses the replay side in the iOS Simulator, or on a device when launched with `-replay`. The UI tests add
`-resetState` (clear stored files and settings) and `-skipFirstRun`.

## `Fixtures/replay.hapticreview`

A `.hapticreview` capture bundle, 24 KB, bundled into the app as a resource.

- **Synthetic, not recorded.** It is written by `ReplayFixture` in `Tests/HapticPreviewKitTests/ReplayFixture.swift`.
  No controller produced it and it says so in its manifest notes.
- One trigger sweep: 120 samples at 100 Hz (1.2 s) of the right trigger pulled against Tactile's Weapon trigger
  preset. The arm follows the finger up to zone 2, lags it through zones 2 to 6 where the effect resists, and
  catches up after the break. Status names follow `GCDualSenseAdaptiveTrigger.Status`.
- One rating, so the bundle has every payload role the reader handles.
- Fixed identifiers and dates, so regenerating it gives the same content.

`ReplayFixtureTests` reads the committed bundle, checks its hashes and compares it with what the generator writes.
After an intentional format change, regenerate it and review the diff:

```sh
TACTILE_REGENERATE_FIXTURES=1 swift test --filter ReplayFixtureTests
```

## Fixtures made inside tests

Nothing else is committed. Each test builds what it needs in a scratch folder and removes it:

- Calibration pairs: `pair-NN/A.tactiletrigger` and `B.tactiletrigger` (ten-zone right-trigger effects), and
  `A.s8` and `B.s8` (0.3 s sine drives), laid out as Haptic Composer's `calibrate pair` does.
- Sampled clips: a sine drive in the WAV container Haptic Composer bakes (PCM, two channels, 3,000 Hz, 16-bit, the
  drive in the high byte) beside a `.tactilepattern` with one audio event.
- Zipped libraries: made with `/usr/bin/zip` from copies of `Samples/Library` files.

The shipped samples in `Samples/Formats` and `Samples/Library` are read in place and never modified.
