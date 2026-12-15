# Engine bindings (gate 5)

Thin layers over the C ABI (`Sources/CTactileHeaders/include/tactile.h`). Each ships
a sample that does the same thing: poll input, Cross → haptic click, Circle → toggle
a weapon effect on R2, left stick → lightbar.

| Binding | Path | Verified here |
|---|---|---|
| Python (ctypes) | `python/` | ✅ hardware-free tests run against the real dylib |
| Unity (P/Invoke, UPM) | `unity/com.tactile.dualsense/` | ❌ not compiled (no Unity/.NET toolchain) |
| Godot 4 (GDExtension) | `godot/` | ❌ not compiled (needs godot-cpp) |
| Unreal (plugin module) | `unreal/TactileUE/` | ❌ not compiled (no Unreal) |

All four cover C ABI 0.4 (trigger presets, `.tactilepattern` playback and
`.tactileprofile` application); each README maps the new C functions to its API.
All four also support C ABI 0.5 trigger documents from JSON or a file.
The C++ bridge used by Godot and Unreal is checked against ABI 0.5 and a
0.4 fixture without document symbols by `scripts/check-c-abi.sh`. These tests
do not build the engine projects.
