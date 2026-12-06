# UI sound cues

Tactile Lab's `AppSounds` (`Services/AppSounds.swift`) plays these files, copied
into the app bundle as the `Sounds` folder. A missing file is silent.

| File | Plays when |
|---|---|
| `controllerConnected.caf` | A controller connects or reconnects |
| `controllerDisconnected.caf` | A controller disconnects |
| `patternSaved.caf` | Composer saves a pattern |
| `exportComplete.caf` | A session, report, profile, trigger document or timing profile is exported |
| `profileApplied.caf` | A profile is applied |
| `analysisComplete.caf` | Sound to Haptics finishes analysing a dropped sound |
| `error.caf` | An error is shown |

48 kHz CAF (or WAV with the same name). Cues never play while system audio
drives the haptics or while a test plays on the controller.
