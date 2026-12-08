# Tactile Lab 2.0

A native SwiftUI workspace for exploring DualSense and DualSense Edge over Bluetooth. Requires Apple silicon and macOS 27. The underlying Tactile package still supports macOS 15 and both Mac architectures.

## Build and run

Open `TactileLab.xcodeproj` in Xcode 27.1, or run `./scripts/run-lab.sh` from the repository root. The Codex Run action invokes the same script. It preserves an already-running app: quit that app yourself to load a newly compiled version.

`./scripts/run-lab.sh --build-only` builds without opening a window. `./scripts/run-lab.sh --simulate` opens the visibly labeled simulation when no app is already running. Simulator scenarios can be selected with `--scenario connected`, `denied`, `no-device`, `multiple`, `split` (four players, one seat held), `stale`, or `failure`. Simulation sends no controller output and establishes no physical acceptance.

The checked-in project is generated from `project.yml` with XcodeGen 2.44.1. Run `xcodegen generate` after changing targets or adding files. The post-generation script sets the Icon Composer file type because this XcodeGen version does not recognize `.icon` automatically. App, unit-test and UI-test schemes are shared. `UITesting` uses a distinct bundle identifier so test teardown does not terminate the normal app.

```sh
xcodebuild -project TactileLab.xcodeproj -scheme TactileLabTests \
  -destination 'platform=macOS,arch=arm64' test
xcodebuild -project TactileLab.xcodeproj -scheme TactileLabUITests \
  -destination 'platform=macOS,arch=arm64' test
```

The UI tests need macOS Automation Mode enabled and have not been run since the 2.0 redesign.

## Usage

Pair a controller in Bluetooth settings, allow Input Monitoring, and select it. The app filters Bluetooth devices before opening them. Shared access is the default; applying Exclusive access performs an orderly reconnect. Connecting and reconnecting leave outputs neutral.

- **Input:** generated front/rear visual reference, live button/stick/trigger/touch overlays, named controls, calibrated motion, battery and report rate.
- **Effects:** lightbar, player/mute LEDs, rumble, adaptive trigger presets and validated custom parameters, parametric haptics, audio-file haptics and host-microphone haptics.
- **Audio:** experimental routing, speaker playback, framing controls, microphone candidate scans and WAV recording.
- **Diagnostics:** firmware, report descriptor sizes, conflicts, GameController correlation, haptics metrics, filtered raw reports and read-only feature snapshots/comparisons. The **Timing profile** card shows each part of the haptics path per route (Bluetooth, USB) with where its value comes from (specified, computed, measured, unmeasured), measures the host send latency from the haptics pump with a controller, and exports a `.tactiletiming` file for a game. End-to-end and actuator values need a contact pickup and stay unmeasured.
- **Players:** every connected controller as a numbered player for local multiplayer and split screen: live sticks, triggers and buttons per controller, identify, move between seats, held seats for disconnected controllers, optional player lights.
- **Tests:** explicit output checks and human Pass/Fail/Skipped/Unverified observations, with local versioned JSON and Markdown export.
- **Composer:** a timeline of parametric effects, audio clips, rumble, trigger and lightbar keys, saved as the library's `.tactilepattern` and played through `Controller.play(_:)`. Drop a sound effect (or File › Import Sound…, Shift-Command-I) for Sound to Haptics: the library analyses it offline and proposes a pattern and trigger effect; Add to Composer puts the sound on a source lane with the proposal as a layer. Layers, multi-select (Command- or Shift-click, Command-A), nudge (arrow keys, Option for 1 ms) and onset snapping help line haptics up with the sound; Export Combined Pattern (Option-Command-E) writes a flat game-ready file.
- **Pattern Library:** 33 authored patterns and 3 trigger documents from `Samples/Library`, searchable, with an offline preview of each (no playback). Open in Composer or Add as Layer.
- **Triggers:** a designer on `TriggerCurve` and `TriggerPreset`. The Share menu exports both triggers as a `.tactiletrigger` document (ids `l2` and `r2`, read by `tactile_trigger_from_document`), imports one, or copies them as code for Swift, C, Unity, Unreal and Godot.
- **Input Lab:** stick drift and suggested dead zone, circularity, trigger travel, button timing and report-interval statistics, computed by the library's `InputAnalysis`. Record, replay and export a controller health report; recordings save as Input Lab JSON and can be exported as or loaded from `.tactileinput` (`InputRecording`).
- **Profiles:** lightbar, player LEDs, triggers and haptic gain per game or player, stored as one `.tactileprofile` per profile through the library's `ProfileStore` (app-only scope and mute LED in `lab-profiles.json`). The active profile's haptic gain is the master gain for every haptic the Lab sends. A 1.x `profiles.json` is migrated on first launch and kept as `profiles.json.migrated`.
- **Menu bar and onboarding:** a menu bar item for status, Stop All and the active profile; a first-run sheet.
- **Settings (Command-comma):** General (default test length, show the welcome again) and Sounds (play sound effects, volume). UI cues play on the Mac's default output only, follow the system's "Play user interface sound effects" unless turned on explicitly, and pause while system audio drives the haptics or a test plays on the controller. The cue files are `Resources/Sounds/<cue>.caf` (`controllerConnected`, `controllerDisconnected`, `patternSaved`, `exportComplete`, `profileApplied`, `error`); a missing file is silent.
- **Languages:** English and Japanese (String Catalog `TactileLab/Localizable.xcstrings`).

Command-1 through Command-9 switch to the first nine sections (Players is Command-6; Composer, Triggers and Input Lab are Command-7 to Command-9; Profiles has no shortcut). The test length in the header applies to every output test. Command-period stops app-owned effects. Command-Shift-R retries the connection, Command-Shift-E exports a report, and Command-0 opens the main window.

Output tests default to three seconds and accept 0.1–60 seconds. Stop All, device changes, disconnect and quit cancel pending operations before requesting neutral outputs. Quit has an independent three-second completion deadline. Raw history, snapshots and receipt history are bounded; visual input updates are limited to approximately 30 Hz. Audio conversion, raw parsing and diagnostics collection run away from the main actor.

## Screenshots for UI review

`./scripts/lab-screenshots.sh <out-dir> [scenario] [light|dark]` runs the `ScreenshotTour` UI test in simulation and exports one PNG per tab. It needs no controller and sends no output.

## Artwork

Original Image Gen sources and exact prompts are retained in `Artwork/`. The controller references are transparent raster artwork in the asset catalog, with SwiftUI live overlays aligned to normalized landmarks. They are generated visual references, not Sony photographs, CAD models or proof of hardware behavior. The PS button is drawn as a plain round button; the generated logo was painted out.

`TactileLab/TactileLab.icon` is the Icon Composer source. The icon uses an ivory controller, graphite background and small cyan accents; Dark/Mono appearances are handled by Icon Composer. Xcode compiles the layered icon into the app's asset catalog and Finder icon.

## Local release

`TactileLab.xcodeproj` signs automatically for team Q73Q75XA2B with the Apple ID signed in to Xcode (Settings > Accounts). `./scripts/release-lab.sh` archives the TactileLab scheme, exports a Developer ID build that Xcode uploads for notarization with that account, waits for Apple, exports the notarized and stapled app, checks the bundle identifier, minimum OS, arm64 binary, hardened runtime, audio-input entitlement and Gatekeeper's notarized verdict, and only then fills `dist/TactileLab` with the ZIP, DMG, checksums and verification records. `--from-archive PATH` reuses an archive. `--signed-only` skips notarization and Gatekeeper's notarized check (users then confirm the first launch under System Settings > Privacy & Security > Open Anyway). No certificate name or notary credentials are kept in the repository or a keychain profile, and no public upload is performed.

Nothing in Tactile Lab 2.0 has been checked against a controller: trigger feel, pattern playback, profile output and haptic gain, Input Lab readings from real reports and system-audio capture are all unverified. Hardware acceptance is deferred at the owner's request. A software pass, decoded packet or successful HID transmission never automatically establishes a felt or heard response. See the current receipt and hardware checklist in `docs/receipts/`.
