# fitzing_engine_spike

Throwaway Flutter runner that proves Fitzing OTA patch apply on a physical
iPhone: download/stage a signed `.fitzingpatch`, interpret FZBC1 bytecode
without JIT, return `42`.

## Quick start

```bash
# Unit-test the interpreter
cd packages/fitzing_patch_runtime && dart pub get && dart test

# Pack a signed spike patch (needs ~/.fitzing/patch_ed25519.pem)
./scripts/pack_spike_patch.sh ios arm64

# Run on a physical device
flutter run --release -d <iphone-id>
# In-app: Stage sample patch → Apply staged (FZBC)
```

See [BUILD.md](BUILD.md) for local-engine and `FITZING_INTERPRETER_PROVED`.

## Layout

| Path | Purpose |
| --- | --- |
| `packages/fitzing_patch_runtime` | FZPATCH1 parse/verify + FZBC1 interpreter |
| `lib/main.dart` | Device checklist UI |
| `scripts/pack_spike_patch.sh` | Emit BC + pack `.fitzingpatch` |
| `scripts/sync_engine.sh` | Bootstrap full Flutter engine sources |
