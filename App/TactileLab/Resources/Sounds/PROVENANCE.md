# Interface sounds: provenance

Every cue is made by `scripts/interface_sounds.py` from arithmetic only: decaying sine waves and filtered noise.
No recording, sample library or machine learning model is involved. The script, its table and these sounds are
dedicated to the public domain under CC0-1.0.

Each file is 48 kHz, mono, 16-bit CAF. To check that the files match the script, run

```sh
python3 scripts/interface_sounds.py --check
```

| Cue | Length (s) | What it is | SHA-256 |
|---|---|---|---|
| `controllerConnected` | 0.630 | Two damped clicks rising, then a latch closing | `df449a0752d0bde5b9a04cfce805a8032a1a7e641d6e9c93781d585ff795dba5` |
| `controllerDisconnected` | 0.360 | A latch letting go: two damped clicks falling | `e6ed40c9c5b1516d8d41392443134640e698d171afebd7176a3ead9d974d735e` |
| `patternSaved` | 0.320 | One damped button click | `f4b49bc4da75952dccb8b0b108d1726defc51bf51ea3585c9b764c34ea319a27` |
| `exportComplete` | 0.580 | A trigger snap, then a low soft thump | `1f75f2fc37ab0388a32443ea37fc2743a0bdd9bcb11811a3cd929510ca8b175d` |
| `profileApplied` | 0.300 | A switch toggled, with a short muted thump | `36917a38368f2efbc575d11b6abc808d6ad7b83ca5d0bfc92e852afc59f514d9` |
| `error` | 0.792 | Two dull clicks, the second lower | `fc72bb29bb1aff6572bf867b0c98b7275875d382ec86862dc6bc18ddb95e825f` |
| `analysisComplete` | 0.835 | Three damped taps rising to a short soft ping | `14dc6807b61a3afe4f6acfa6d6c1a0e44ac7fe40e14e0d7e8816a488a2e28982` |
