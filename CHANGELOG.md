# Changelog

Both the Swift API and the C ABI follow [Semantic Versioning](https://semver.org).
Before 1.0.0, minor versions may break the Swift API; the C ABI major
(`TACTILE_ABI_VERSION_MAJOR`) changes on every incompatible C change.

## [Unreleased]

- The app, disk image, zip and `CTactile.xcframework` now carry LICENSE, NOTICE
  and the third-party notices, and both release scripts fail without them. The
  notices give the trigger effect generator's exact copyright line and licence.
- Tactile Lab's interface sounds are now synthesized by
  `scripts/interface_sounds.py` and released under CC0-1.0. Cue names and
  lengths are unchanged.
- Unity, Godot and Unreal can now resolve trigger documents by ID or use the
  first entry. The shared native adapter passes hardware-free tests with ABI
  0.5 and a 0.4 compatibility fixture. Engine builds remain unverified.

## [0.5.0] — 2026-12-08

Tactile 0.5.0 and Tactile Lab 2.0.0 (Developer ID signed, not notarized; first launch: System Settings >
Privacy & Security > Open Anyway). 0.4.0 was
never tagged, so its entries below ship in this release, and the C ABI is 0.5. Nothing below has
been checked on a controller yet: the feel of trigger presets, live pattern
playback, profiles and system-audio haptics are UNVERIFIED on hardware; the
tests are hardware-free.

### Added — authoring (audio to haptics, pattern library)
- `AudioHapticAnalyzer` / `AudioHapticAnalysis` (TactileHaptics): offline
  analysis of a sound effect (level, spectral centroid, low-band share, onsets)
  and a proposed, editable `HapticPattern` (clicks and impacts from onsets,
  rumble or tones from the envelope, frequency from the band) plus a proposed
  trigger effect for weapon-like transients. Deterministic; tested on synthetic
  signals.
- `HapticLibraryIndex` (`index.json`, format `tactile.library`) and
  `Samples/Library/`: 33 authored patterns and 3 trigger documents (weapons,
  footsteps, vehicles, impacts, interface, environment), checked byte for byte
  by the tests. The feel of every entry is unverified on hardware.
- Tactile Lab: Sound to Haptics (drop or import a sound; waveform with the
  proposal over it; Add to Composer, Save Pattern, Save Trigger), a Pattern
  Library section with search and offline previews, and Composer upgrades —
  the source sound as a lane, layers, multi-select, nudge (← →, ⌥ for 1 ms,
  ⌘[ ⌘]), snapping and Align to Nearest Onset, Export Combined Pattern (⌥⌘E).

### Changed — licence
- Tactile and Tactile Lab are now licensed under the Apache License 2.0 (was
  MIT), with a `NOTICE` file. The C header and the Unity package metadata say so.
  Releases before 1 December 2026 stay under MIT; adapted third-party code keeps
  its own licence (`THIRD_PARTY_NOTICES.md`).

### Added — content formats (0.5)
- `docs/Formats.md` specifies the four JSON formats a game loads
  (`.tactiletrigger`, `.tactilepattern`, `.tactileprofile`, `.tactiletiming`):
  versioning, unknown fields, stable encoding, derived fields. Examples in
  `Samples/Formats/` are checked byte for byte against the encoder.
- `TriggerDocument` / `TriggerDocumentEntry` (TactileCore): named trigger
  effects (`.tactiletrigger`, schema 1) with lookup by id, validation (duplicate
  ids, out-of-range parameters), and the wire bytes and sampled curve written
  beside each spec for readers that do not decode specs.
- `HapticsTimingProfile`, `TimingRoute`, `ActuatorProfile`, `TimingValue`
  (TactileCore): per-route latency (Bluetooth 0x32, USB audio) and actuator
  response for scheduling haptics against audio (`.tactiletiming`, schema 1).
  Every number carries a status (`specified`, `computed`, `measured`,
  `unmeasured`); nothing in the library is measured. `parametricLeadMs` and
  `streamedLeadMs` are null until every part is known.
- TactileCore stays Foundation-free: the JSON file helpers for these types are
  in TactileHaptics (`encoded()`, `init(data:)`, `write(to:)`).

### Added — C ABI 0.5 (additive; 0.4 callers keep working)
- `tactile_trigger_from_document` and `tactile_trigger_from_document_file`:
  an effect (and the trigger it was designed for) from `.tactiletrigger` JSON
  by id. Python: `TriggerEffect.from_document[_file]` (tested). Unity, Unreal
  and Godot can call the C functions directly; no wrappers yet.

### Changed — performance (0.5)
- Real-time path: no allocation and no locks on the audio thread (tap,
  ScreenCaptureKit handler, `PCMInput`, `HapticAudioPipeline`), and the pump
  never blocks: mixer state in atomics with a fixed voice pool, metrics merged
  with a try-lock and sorted outside it, report buffers reused.
  New pointer-based calls: `PCMInput.feed(left:right:)`,
  `feed(interleaved:channelCount:)` with a buffer pointer,
  `HapticAudioPipeline.process(left:right:)` and `process(interleaved:channelCount:)`,
  `HapticFilterChain.process(left:right:)` on buffer pointers,
  `SPSCRingBuffer.writeInterleaved`, `HapticsReportBuilder.build(samples:into:)`,
  `CRC32.seal`/`checksum` on raw buffers, `HapticsMixer.gain`.
- `StreamingResampler` tabulates its kernel and uses vDSP. Release CPU time
  per 10 ms of 48 kHz stereo (`HotPathTimingTests`): resampler 236 → 49 µs,
  whole system-audio pipeline 291 → 52 µs; report 0x32 build + CRC 811 → 387 ns.
  Output matches the previous direct evaluation within 2·10⁻⁴.

### Fixed (0.5)
- Metrics snapshots sorted 6,000 values while holding the lock the pump
  thread takes every tick.
- `HapticPatternPlayer.start()` during playback let the cancelled run write
  after the new one began (two producers on the ring), and up to 100 ms of
  queued PCM could survive `stop()`.
- `PCMInput.droppedFrames` and `AudioTapSource` start/stop were unsynchronised
  across threads.
- A non-finite compressor threshold gave NaN gains; it now turns the
  compressor off.

### Added — Swift
- Trigger effects: `TriggerEffectSpec` (the factory call behind an effect, Codable
  with a `type` field, decodable from wire bytes), `TriggerCurve` / `.curve`
  (resistance, vibration amplitude and frequency over trigger travel 0…1, with
  time-resolved envelopes for machine and galloping) and `TriggerPreset` (off,
  weapon trigger, bow draw, brake pedal, click/detent, machine gun, gallop).
  `TriggerSide` moved to TactileCore (still re-exported by `Tactile`) and is Codable.
- Haptic patterns: `HapticPattern` (`.tactilepattern` JSON, schema version 1) with
  tracks of parametric effects, audio clips (path, gain, trim, side), rumble,
  trigger changes and lightbar keys (step or linear).
  `HapticPatternRenderer.renderOffline` renders per-actuator PCM at 3 kHz without
  a device, deterministically (`HapticPreview`: floats, 8-bit samples, waveform
  peaks). `HapticPatternPlayer` streams that render into the mixer and sends
  trigger/lightbar changes on a clock; `Controller.startPattern` / `play(_:)`.
- System audio to haptics: new `TactileSystemAudio` product with
  `SystemAudioHapticsSource` (ScreenCaptureKit audio-only capture of all system
  audio except this process, or one app). Needs the Screen Recording permission
  (`hasPermission`, `requestPermission()`). `HapticFilterChain` /
  `HapticFilterSettings` (low-pass or band-pass, gain, compressor, gate; presets
  passthrough, music, game) and `HapticAudioPipeline` in TactileHaptics.
- Input analysis: `InputRecording` (Codable, record/replay,
  `Controller.recordInput`) and `InputAnalysis` (stick drift and recommended dead
  zone, circularity, trigger travel, button timing, report interval statistics,
  sequence gaps), `IntervalStatistics`.
- Profiles: `ControllerProfile` (lightbar, player LEDs, triggers, haptic gain,
  preferred pattern), `Controller.apply(_:)`, `ProfileStore` (JSON files in
  Application Support, injectable directory).
- `TactileCodeExport` / `CodeLanguage`: snippets for trigger effects, presets,
  patterns and profiles in Swift, C, Unity C#, Unreal C++ and Godot GDScript.
- USB: connection-level golden tests for the existing USB path (0x01 in, 0x02
  out). Whether USB needs the Bluetooth lightbar-release step is unverified.

### Added — C ABI 0.4 (additive; 0.3 callers keep working)
- `tactile_trigger_from_preset` with `tactile_trigger_preset` values.
- `tactile_pattern_load_file/load_json/free/duration/render`,
  `tactile_pattern_play/stop/is_playing` (non-blocking, one pattern per controller).
- `tactile_profile_apply_file/json`.
- Bindings: Python (tested), Unity, Unreal and Godot (not compiled here).

### Added — Tactile Lab 2.0, December pass
Unit-tested and rendered offscreen in simulation only; not run against a
controller, and the real windows have not been reviewed since these changes.
- Trigger Designer **Share** menu: export both triggers as a `.tactiletrigger`
  document (ids `l2`, `r2`; what `tactile_trigger_from_document` reads), import
  one, or copy as code.
- Diagnostics **Timing profile** card: each part of the haptics path per route
  with where its value comes from, the lead a game should apply once every part
  is known, host send latency measured from the haptics pump (needs a
  controller), and export as `.tactiletiming`. End-to-end and actuator values
  need a contact pickup and stay unmeasured.
- **Settings** (⌘,): General (default test length, show the welcome again) and
  Sounds. UI sound cues (`controllerConnected`, `controllerDisconnected`,
  `patternSaved`, `exportComplete`, `profileApplied`, `error`) from
  `Resources/Sounds/<cue>.caf`, on the default output only, debounced (80 ms),
  following the system's UI-sound setting unless turned on explicitly, and
  silent while system audio drives the haptics or a test plays on the
  controller, or when the default output is the controller itself. The sound
  files are not in the repository yet; missing files are silent.
- **Japanese** localisation (String Catalog, about 500 strings). Status-bar
  messages built at run time are still English.
- Design pass: one design-token file, signal-orange accent, content on plain
  surfaces with Liquid Glass kept to the control layer, units and number
  formats through FormatStyle, aligned preset tiles, ⌘S / ⇧⌘S in Composer,
  default window 1180 × 780. The unit-test host no longer opens a window.
- `ScreenRenderTests` (opt-in) renders every screen offscreen to PNG in light,
  dark, minimum size and Japanese.

### Added — Tactile Lab 2.0 (app version 2.0.0, build 3)
Checked by unit tests in simulation only; nothing below has run against a
controller, and the redesigned screens have not been re-checked in the running app
since these changes.
- New sections: **Composer** (timeline editor saving `HapticPattern`, played
  through `Controller.play(_:)`), **Triggers** (designer on `TriggerCurve` and
  `TriggerPreset`, Copy as Code in all five languages), **Input Lab** and
  **Profiles**. ⌘7–⌘9 open Composer, Triggers and Input Lab.
- Speaker & Audio redesign with a capabilities card and stream stats; Effects,
  Diagnostics and Tests as glass cards; a system-audio-to-haptics card on Effects
  (`TactileSystemAudio`, needs Screen Recording); a menu bar item; first-run
  onboarding.
- Input Lab runs on the library's `InputAnalysis` (drift and dead zone,
  circularity, trigger travel, button timing, `IntervalStatistics`) instead of
  the app's own analyzer, which is removed. Recordings still save as Input Lab
  JSON (frames plus per-report times) and can also be exported as, or loaded
  from, `.tactileinput` (`InputRecording`; report times are not part of that format).
- Profiles are stored through the library's `ProfileStore`: one `.tactileprofile`
  file per profile, readable by `ControllerProfile`, the C ABI and the bindings.
  Scope, mute LED, order and the active profile live in `lab-profiles.json` beside
  them. Profiles can be imported from and exported as `.tactileprofile`.
- The active profile's haptic gain is applied: it sets the haptics mixer's master
  gain for every haptic the Lab sends (effects, audio files, microphone, patterns,
  system audio), and the receipt records it.

### Changed — Tactile Lab 2.0
- Circularity error is now the library's shape error (RMS deviation of the outline
  from its own mean radius); short travel shows as the mean outer radius instead.
  Polling percentiles are nearest-rank; the dead-zone suggestion follows
  `InputAnalysis.recommendedDeadZone`.
- Profile haptic gain is a 0–1 master gain (was a stored, unused 0–4 value).
- A Tactile Lab 1.x `profiles.json` is migrated on first launch (gains above 1
  become 1) and renamed `profiles.json.migrated`; it is not deleted.

## [0.3.0] — 2026-11-09 (release candidate)

### Added — C ABI 0.3 (additive; 0.2 callers keep working)
- Speaker: `tactile_speaker_open/close/write_pcm/write_opus/set_destination/flush/get_stats`.
  Report 0x36 now follows public implementations (daidr/dualsense-tester and
  dualsense-bridge, both MIT; facts only). It is 398 bytes with control, haptics and
  speaker/headphone sub-packets, and goes out every 10.667 ms. The haptics pump sends it
  in place of 0x32 while audio is queued, so haptics and speaker share one stream on the
  controller's own connection. PCM at any rate is resampled to 45 kHz and encoded as
  CBR 160 kb/s stereo CELT, giving 200-byte frames. Bounded queue, silence on underrun,
  and the stream ends after the idle time.
  Swift: `SpeakerQueue`, `Controller.attachSpeaker`, `SpeakerPacketSource`. The pre-0.3
  guessed layout remains as `SpeakerAudioFraming.Layout.lengthPrefixed`.
- `tactile_controller_set_audio`: headphone/speaker/mic volume and output path, over
  Bluetooth (0x31) and USB (0x02).
- `tactile_controller_info`: `vendor_id`, `product_id`, HID `product` string,
  `capabilities` (`TACTILE_CAP_*`) and `capabilities_unverified`.
- `tactile_input_state`: `headphones` and `microphone` (status byte 53), `host_time_ns`.
- `tactile_haptics_metrics`: `buffered_ms`, `report_period_us`, `estimated_latency_ms`,
  `running`, `sending`. Swift: `Controller.hapticsSending`, `HapticsPump.isSending`.
- Constants for the pad's USB audio function: product names, IDs, 4-channel order.

### Changed
- Report 0x32 is 142 bytes including the report ID (was 141), sized from the controller's
  descriptor when it declares the report. The control sub-packet defaults to `FE` plus
  five `0x10` buffer bytes (was `FE 00 00 00 00 FF`). Both changes follow dualsense-bridge.
- `SpeakerStream` (file playback in tactilectl and Tactile Lab) uses the new 0x36 layout and
  10.667 ms cadence with a 160 kb/s CBR default; tactilectl's default speaker volume is 0x64.

### Fixed
- Audio haptics after rumble: SDL documents `valid_flag0` bit 1 as disabling audio
  haptics. The rumble-off report sent when the 0x32 pump starts, and the neutral
  report sent while it runs, are now followed by a report with the bit clear.
- `TactileVersion.string` / `tactile_version_string()` reported 0.1.0; now 0.3.0.

### Verified in software only
- Byte-exact vectors for 0x32 (sequence and counter wrap), 0x36 (Bluetooth and USB),
  audio routing and the hand-back pair, generated by `tools/gen_vectors.py`.
- 0x32 and 0x36 cross-checked against public references: SDL and Linux implement
  neither. Sources and conflicts are listed in PROTOCOL.md. macOS's Opus encoder gives
  exactly 200-byte CBR frames. Nothing new
  was verified on hardware; see TESTING.md "Tactile 0.3 — engine hardware checklist".

## [0.2.0] — 2026-10-27

### Changed — Tactile Lab 1.1
- Liquid Glass layout: a sidebar of lab sections and connected controllers, the controller
  picker, test length and Stop All in the glass toolbar, and a floating status bar.
- Named controls light up as tinted glass; player cards are tinted with each player's colour.
- `scripts/release-lab.sh --signed-only` builds Developer ID signed downloads without notarization.

### Added — multiple controllers / split screen
- `PlayerSlots` (TactileCore): stable player numbers 1–8 keyed by controller identity;
  seats held across disconnects; assign/swap/release; `LightbarColor.player(_:)`.
- `PlayerAssigner` (Tactile): attaches to a `ControllerManager`, optional automatic
  player LEDs and lightbar colours.
- C ABI 0.2 (additive): `tactile_context_set_player_options`, `tactile_context_get_player`,
  `tactile_context_assign_player`, `tactile_context_release_player`,
  `tactile_controller_get_player`, `TACTILE_EVENT_PLAYER_CHANGED`. Player lights default
  off for C hosts.
- Bindings: Python `Context.player()/players()/assign_player()`, Unity
  `TactileManager.GetPlayer()/AssignPlayer()/PlayerChanged` and a split-screen sample,
  Godot `TactilePad.player` (all nodes share one context), Unreal per-player functions.
- Tactile Lab: Players tab, player chips in the header, `--scenario split`.

### Fixed
- `ControllerManager` could deadlock when a lifecycle event was emitted while an event
  stream was being cancelled (it yielded while holding the lock its onTermination
  handler takes). Emission now uses a separate lock.
- Tactile Lab controller artwork no longer shows a PlayStation logo.

### Added (experimental — gate 6, unverified protocol facts)
- `AudioSettings` on `OutputState`: headphone/speaker/mic volume and output path.
- `HIDDescriptor`: report-descriptor parser (sizes of every input/output/feature report).
- `SpeakerAudioReportBuilder` (report 0x36, configurable framing) and the new
  `TactileAudio` module: Opus encode/decode via the system codec, `SpeakerStream`,
  `MicUplinkDecoder`.
- `UplinkScanner` / `UplinkExtractor` to locate an Opus microphone stream in raw input.
- `FeatureSnapshot` + diff for Edge profile / stick-module research (read-only).
- `DeviceConnection.rawInputReports()` and `sendExperimentalOutputReport(_:)`.
- `Controller` experimental API and `tactilectl` commands: `descriptor`, `audio`,
  `speaker`, `mic-scan`, `mic-record`, `features`, `features-diff`.
- Not exposed through the C ABI yet.

## [0.1.0] — 2026-09-22

### Added
- `TactileCore`: CRC-32, parsers for input reports 0x01 (USB and Bluetooth reduced)
  and 0x31, Edge buttons, IMU calibration (0x05), pairing (0x09), firmware (0x20),
  output builders for 0x31/0x02 and 0x32, the full trigger-effect family, LED
  encodings, firmware feature gating, rate limiter. Golden-byte tests throughout.
- `TactileTransport`: CoreHID discovery and I/O, shared/exclusive modes, rate-limited
  coalescing output, CRC gate, neutral-on-close, crash-recovery journal, Input
  Monitoring helpers, IORegistry conflict detection.
- `TactileHaptics`: resampler, TPDF dither, SPSC ring, mixer with parametric effects
  and rumble emulation, time-constraint pump with metrics, AVAudioEngine tap and
  file sources.
- `TactileBridge`: GameController pairing by uniqueness or input correlation.
- `Tactile`: `ControllerManager` and `Controller` with reconnect handling.
- C ABI 0.1 (`tactile.h`, `libCTactile.dylib`), header check, C++ and Swift samples.
- `tactilectl` and `tactile-probe`.
- Engine bindings: Python (ctypes), Unity (P/Invoke), Godot 4 (GDExtension), Unreal (plugin).

### Not yet verified on hardware
- Everything marked ⚠️/🔬 in `PROTOCOL.md`.
