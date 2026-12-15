# Tactile for Unreal Engine (plugin module)

The main Unreal DualSense plugin is Windows-only; this one targets macOS.

1. `bindings/unreal/install-thirdparty.sh` (copies `tactile.h` and a universal
   arm64 + x86_64 dylib; `ARCHS=arm64` for a single architecture).
2. Copy `bindings/unreal/TactileUE` into your project's `Plugins/` folder, regenerate
   project files and build.
3. Use `UTactileSubsystem` from C++ or Blueprints (`Get Game Instance Subsystem`),
   or drop `ATactileDemoActor` into a level.

Ticked on the game thread; output calls never block. The subsystem follows
whichever DualSense is reporting: if its controller goes away and another one is
connected, it switches to that one. Not compiled by the author
(no Unreal install available).

## C ABI 0.4

| C function | `UTactileSubsystem` |
|---|---|
| `tactile_trigger_from_preset` | `TriggerPreset(ETactileTriggerPreset)` |
| `tactile_pattern_load_file` / `_play` / `_stop` / `_is_playing` | `PlayPatternFile(Path)` (cached per path), `StopPattern()`, `IsPatternPlaying()` |
| `tactile_profile_apply_file` | `ApplyProfileFile(Path)` |

## C ABI 0.5

Use `UTactileSubsystem::TriggerFromDocument(Json, Id, Effect, Side)` or
`TriggerFromDocumentFile(Path, Id, Effect, Side)` from Blueprint or C++.
Check the returned result before using Effect. Side is -1 if unspecified.
Re-run the third-party installer to include the shared decoder header.
An empty ID selects the first entry. Resolve effects at load time. With ABI 0.4,
document lookups return a version error and earlier functionality stays available.

Relative paths resolve against the project's Content directory. Not compiled;
none of it has run on a controller.
