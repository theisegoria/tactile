# Haptic Preview device checks

Status: **not run.** Every row needs an iPhone on iOS 27 and a DualSense or DualSense Edge paired in Settings › Bluetooth.
The automated tests run on the recording output and the replay fixture, with no controller, so none of them stands in
for a row here. Record the iPhone model, the iOS build, the controller model and its firmware with each result.

The phone drives the controller through Apple's GameController driver and Core Haptics. That is a different path from
Tactile's own HID output on the Mac, so no result here changes a row of `docs/receipts/hardware-acceptance.md`.

| Check | Procedure | Current result |
|---|---|---|
| Connection | Pair the controller, open the app, read the Controller screen: state, name, battery and localities. | Unverified |
| Localities | Note whether the left and right handle localities are listed, and whether Buzz left and Buzz right are felt on the matching side. | Unverified |
| Native playback | Play each library clip in native mode. Note which are felt, on which side, and any that are silent. | Unverified |
| Rendered playback | Play the same clips in rendered mode, plus one sampled clip baked by Haptic Composer and one `.s8` drive. | Unverified |
| Player | With "Try the advanced player first" on, play a clip and read which player the clip screen names. Note whether the advanced player failed. | Unverified |
| Curve length | Play a rendered clip longer than 2 s and check the intensity keeps following the signal to the end (curves are sent in 16-point pieces). | Unverified |
| Stop All | Start a looping clip, tap Stop All once, confirm silence and both triggers released. | Unverified |
| Leaving the app | Start a clip and apply a trigger effect, then go to the Home Screen. Confirm silence and both triggers released. | Unverified |
| Disconnect and reconnect | Switch the controller off during a clip, switch it on again. Confirm it is quiet and both triggers are off after it reconnects. | Unverified |
| Weapon and feedback triggers | On the Trigger screen apply Weapon trigger and a feedback effect to R2, then L2. Note what is felt and whether the read-back mode matches. | Unverified |
| Trigger read-back | Note whether the read-back ever says the trigger did not accept an effect that was in fact felt, or the reverse. | Unverified |
| Trigger positions | Apply feedback at positions 0, 3, 6 and 9 and note where the resistance starts, to check that position p maps to p/9. | Unverified |
| Vibration frequency | Apply vibration effects of 20, 60 and 120 Hz. GameController takes a normalized frequency, sent as Hz/255; note whether the rates feel right. | Unverified |
| Trigger off | Tap Off and confirm both triggers release and read back off. | Unverified |
| Unofficial effects | Pick Bow draw, Machine gun and Gallop. Confirm the app says they are not available and sends nothing. | Unverified |
| Gain | Compare a weapon effect at 25%, 50% and 100% gain. Note whether 25% matches Haptic Composer's Mac trial at its default. | Unverified |
| Trigger sweep | Apply Weapon trigger, record a slow pull, export the review bundle and check the arm position against the designed zones. | Unverified |
| Calibration session | Answer one operator-mode material-resistance session (16 trials or fewer) entirely on the phone. Confirm the gain stays held and no setting names appear. | Unverified |
| Approximate trials | Open an `.s8` pair with approximate trials off, then on. Confirm the skip reason, the on-screen warning and `"fidelity": "approximate"` in the answer. | Unverified |
| Files and AirDrop | AirDrop a `.tactilepattern`, a `.tactiletrigger`, an `.s8`, a sampled clip with its `.wav`, and a zipped library folder to the phone and open each. | Unverified |
| Sending back | Share an answer file and a `.hapticreview` bundle to the Mac by AirDrop and confirm they arrive whole. | Unverified |
| Lightbar | Play a pattern with lightbar keys and note whether the light changes (`GCDeviceLight` on a DualSense is inferred, not confirmed). | Unverified |
| DualSense Edge | Repeat Connection, Native playback and Weapon and feedback triggers with a DualSense Edge. | Unverified |
| Play on iPhone latency | Median time from the Mac button to the first felt pulse, written down. Needs the local link, which is not built yet. | Unverified |
| Side by side | Run the Side by Side session against Tactile Lab on the Mac and file its note beside the hardware acceptance record. | Unverified |

Mark a row Pass or Fail only from a physical observation, with what was felt written beside it.
