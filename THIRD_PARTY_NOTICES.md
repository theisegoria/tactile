# Third-party notices and licence decisions

Tactile and Tactile Lab are licensed under the Apache License 2.0 (see `LICENSE` and
`NOTICE`); releases before 1 December 2026 were MIT. This file records every external
source, what was taken from it, and how its licence was honoured. The adapted code
listed here keeps its own licence. `PROTOCOL.md` lists which fact came from which source.

## Nielk1 — TriggerEffectGenerator gist (MIT)

`Sources/TactileCore/TriggerEffect.swift` is adapted from Nielk1's
TriggerEffectGenerator (C#). Parameter ranges, zone bitfields and byte layouts
follow the gist; the Swift is a new translation. `Sources/TactileCore/TriggerCurve.swift`
follows the gist's notes on zone semantics.

Source: <https://gist.github.com/Nielk1/6d54cc2c00d2201ccb8c2720ad7538db>. The notice
below is the header of `ExtendInput.DataTools.DualSense.TriggerEffectGenerator.cs` at
revision `f73a299fdc52f43be84d39e62734192ad82bb393` (7 October 2022).

> MIT License
>
> Copyright (c) 2021-2022 John "Nielk1" Klein
>
> Permission is hereby granted, free of charge, to any person obtaining a copy
> of this software and associated documentation files (the "Software"), to deal
> in the Software without restriction, including without limitation the rights
> to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
> copies of the Software, and to permit persons to whom the Software is
> furnished to do so, subject to the following conditions:
>
> The above copyright notice and this permission notice shall be included in all
> copies or substantial portions of the Software.
>
> THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
> IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
> FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
> AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
> LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
> OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
> SOFTWARE.

## SDL3 — `SDL_hidapi_ps5.c` (zlib)

Used for protocol facts (report layouts, field names). **No SDL code was copied**
into this repository, so no files carry the zlib notice. If code is adapted from SDL
in future, keep the zlib notice in that file and mark it as modified.

## SAxense (MPL-2.0) — decision: clean-room

The Bluetooth audio-haptics framing (`Sources/TactileCore/HapticsReport.swift`) is
implemented **clean-room** from the facts listed in `PROTOCOL.md §Haptics`. No
SAxense source was read into or adapted for this repository, so no MPL-2.0 files
exist here. Unconfirmed framing details are configurable (`HapticsFraming`).

## Linux `hid-playstation.c` (GPL-2.0-or-later) and dualsensectl (GPL-2.0)

Read for **facts only** (offsets, flag bits, calibration maths). No code was copied
or translated.

## Bluetooth audio references — facts only

Read for the layout and timing of reports 0x32, 0x36 and 0x39. No code was copied or
translated, so no files carry these licences.

- MIT: daidr/dualsense-tester, matt400/dualsense-bridge (since renamed
  controller-udp-bridge) and awalol/DS5Dongle (second-hand, as cited by others).
- AGPL-3.0: GeorgLegato/LinuxAudio4Dualsense5, from SundayMoments/DS5_Bridge.
- GPL-2.0: KytyPS5 pull request 148.
- Dr.QP's "SAxense feasibility" notes (a description of SAxense).

## Repositories without a licence

nondebug/dualsense and the Opus-audio lead: facts only.

## Trademarks

DualSense and PlayStation are trademarks of Sony Interactive Entertainment Inc.
Tactile is not affiliated with or endorsed by Sony Interactive Entertainment and
uses no Sony logos.
