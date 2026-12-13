# Tactile

**Full-feature Bluetooth support for DualSense and DualSense Edge controllers on macOS.**

Tactile is a Swift package (with a C ABI) that gives macOS apps and game engines the
parts of the DualSense feature set that Apple's GameController framework does not
expose: HD audio-haptics over Bluetooth, every adaptive-trigger effect, lightbar,
player and mute LEDs, calibrated IMU, and the Edge's paddles and Fn buttons.

It works *alongside* GameController: GameController keeps doing discovery and
standard input; Tactile talks to the controller's HID protocol directly for the rest.

![Tactile Lab's Players tab: four controllers as players 1–4, each with live sticks, triggers and buttons](docs/images/players-dark.png)

![Tactile Lab's Input tab: live controller diagram with sticks, triggers and named controls](docs/images/input-light.png)

*Tactile Lab, the companion macOS app (`App/`), shown in its simulation mode: no
controller was connected for these captures.*

> Status: 0.5.0 was released on 8 December 2026, Developer ID signed and not notarized
> (0.4.0 was never tagged and ships with 0.5). All software
> gates (0–4) are built and unit-tested, but
> **nothing has been verified on a controller yet** — see `docs/receipts/` and the
> status column in `PROTOCOL.md`.

## What it can and cannot do

- ✅ Any app or engine that links Tactile gets the full feature set.
- ❌ It cannot add features to games that do not link it. That would need a
  system-wide virtual controller (restricted Apple entitlement
  `com.apple.developer.hid.virtual.device`); out of scope.

## Requirements

- macOS 15 or later (CoreHID), Apple silicon (Intel builds but is untested)
- Swift 6 toolchain (Xcode 16+)
- **Input Monitoring** permission for the host app (see `docs/Permissions.md`)

## Modules

| Module | Purpose |
|---|---|
| `TactileCore` | Pure protocol logic: CRC, report parsers/builders, trigger effects, calibration. No I/O. |
| `TactileTransport` | CoreHID discovery, report I/O, reconnects, shared/exclusive modes, permission checks. |
| `TactileHaptics` | Float PCM → 3 kHz 8-bit stereo, real-time 10.67 ms report pump, audio-tap and parametric sources. |
| `TactileBridge` | Pairs HID devices with `GCController`s by Bluetooth MAC address. |
| `TactileSystemAudio` | System audio (or one app) to haptics via ScreenCaptureKit; needs Screen Recording. |
| `TactileAudio` | **Experimental.** Speaker/headphone audio (Opus, report 0x36) and microphone uplink research, via the system Opus codec. |
| `Tactile` | High-level `Controller` facade. |
| `CTactile` | C ABI (`include/tactile.h`) for engines and non-Swift hosts. |
| `tactilectl` | CLI demo and hardware test harness. |

## Quick start

For a native graphical tester, open **[Tactile Lab](App/README.md)** with
`./scripts/run-lab.sh` or `TactileLab.xcodeproj`. Tactile Lab 2.0 requires Apple
silicon and macOS 27. Besides the input, effects, audio, diagnostics, tests and
players screens it has a haptic pattern Composer, a Trigger Designer, an Input Lab
(on `InputAnalysis`) and Profiles (on `ProfileStore`), with local session exports
and a visibly labeled simulation for use without hardware. Physical Bluetooth
acceptance remains deferred; see the [October audit](docs/receipts/audit-2026-10-18.md).

```swift
import Tactile

let manager = ControllerManager()          // shared mode by default
for await controller in manager.connectedControllers() {
    try await controller.setLightbar(LightbarColor(red: 255, green: 0, blue: 128))
    try await controller.setTrigger(.right, try .weapon(start: 3, end: 6, strength: 8))
    try await controller.play(.click())      // Bluetooth audio haptics

    for await event in await controller.inputEvents() {
        if event.state.buttons.contains(.paddleLeft) { /* DualSense Edge paddle */ }
    }
}
```

```bash
swift run tactilectl permission           # grant Input Monitoring to your terminal
swift run tactilectl info
swift run tactilectl trigger right weapon 3 6 8
swift run tactilectl haptic --effect click
```

## Multiple controllers (local multiplayer, split screen)

Every connected controller gets a player number, 1–4 by default (up to 8). A
controller that disconnects keeps its seat and comes back as the same player; when
every seat is taken, the lowest seat held for a disconnected controller is reused.
Optionally, each controller shows its number on the player LEDs and its player
colour (blue, red, green, pink) on the lightbar.

```swift
let manager = ControllerManager()
let players = PlayerAssigner()          // PlayerOptions: capacity, holdDisconnected, applyLights, colors
players.attach(to: manager)

if let p2 = players.controller(forPlayer: 2) {
    try await p2.setTrigger(.right, try .weapon(start: 3, end: 6, strength: 8))
}
players.assign(someController, to: 1)   // swaps with whoever was player 1
```

C hosts use `tactile_context_get_player`, `tactile_context_assign_player` and
`TACTILE_EVENT_PLAYER_CHANGED` (ABI 0.2). The Unity, Godot, Unreal and Python
bindings expose the same per-player API; Unity ships a split-screen sample. All
controllers share the Mac's Bluetooth radio, and running audio haptics on several
at once has not been measured on hardware.

C ABI 0.3 (additive) adds the speaker (`tactile_speaker_*`: PCM at any rate or Opus
frames in report 0x36, sent with the haptics on one 10.667 ms stream), audio routing and
volume (`tactile_controller_set_audio`), capability bits and USB identity in
`tactile_controller_info`, the headset state in `tactile_input_state`, and
latency estimates in the haptics and speaker stats. Every new path rests on
unverified protocol facts; `capabilities_unverified` says so at run time.

C ABI 0.4 (additive) adds named trigger presets (`tactile_trigger_from_preset`),
haptic patterns (`tactile_pattern_load_file/load_json/render/play/stop/is_playing`,
`.tactilepattern`) and profiles (`tactile_profile_apply_file/json`,
`.tactileprofile`). The Python binding's tests cover them without hardware; the
Unity, Unreal and Godot wrappers were not compiled. None of it has run on a controller.

C ABI 0.5 (additive) reads trigger documents (`tactile_trigger_from_document[_file]`,
`.tactiletrigger`): named effects authored in Tactile Lab's Trigger Designer and
looked up by id. `docs/Formats.md` specifies every content format a game loads
(`.tactiletrigger`, `.tactilepattern`, `.tactileprofile`, and the `.tactiletiming`
latency and actuator profile used to schedule haptics against audio).

## Documentation

- `PROTOCOL.md` — every protocol fact, its source, and verification status
- `docs/Formats.md` — the JSON content formats (triggers, patterns, profiles, timing)
- `TESTING.md` — manual hardware checklist
- `docs/Permissions.md`, `docs/Sandboxing.md`, `docs/Coexistence.md`, `docs/Distribution.md`
- `THIRD_PARTY_NOTICES.md` — attributions and licence decisions

## Licence

Apache License 2.0. See `LICENSE`, `NOTICE` and `THIRD_PARTY_NOTICES.md` (adapted third-party code keeps its own licence). Releases before 1 December 2026 were MIT.

## Trademarks

Tactile is an independent project for DualSense controllers. It is **not affiliated
with, sponsored by, or endorsed by Sony Interactive Entertainment**. "DualSense" and
"PlayStation" are trademarks of Sony Interactive Entertainment Inc. and are used here
only to describe compatibility. No Sony logos are used.
