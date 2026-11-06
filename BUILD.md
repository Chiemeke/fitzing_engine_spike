# Fitzing engine spike — build and device checklist

Pinned Flutter: **3.41.6**  
Engine revision: **425cfb54d01a9472b3e81d9e76fd63a4a44cfbcb**  
Engine source (this machine): `/Users/dnuel/Documents/flutter/engine`

## What “apply” means today

The store-signed **FZBC1** interpreter lives in
`packages/fitzing_patch_runtime`. It walks downloaded bytecode with no JIT and
no executable pages. That is enough to prove the App Store–compatible *shape*
of code push (interpreter in binary, patch is data).

Replacing Flutter UI / Dart AOT still requires the **custom engine fork**
(Dart VM interpreter + linker). Sync it with `./scripts/sync_engine.sh` when
ready for that phase. Do **not** set `FITZING_INTERPRETER_PROVED=true` until a
physical iPhone release build has applied a packed patch and returned `42`
with clean logs.

## Pass criteria (physical iPhone)

1. Release build (stock or `--local-engine=ios_release`).
2. `./scripts/pack_spike_patch.sh ios arm64` then Stage + Apply in the spike app.
3. Apply returns **42**; boot sentinel cleared.
4. No crash with `Unable to JIT` / no `mprotect` to executable pages.

Then rebuild with `--dart-define=FITZING_INTERPRETER_PROVED=true` and flip
`SpikeStatus` via that define.

## Host unit tests

```bash
cd packages/fitzing_patch_runtime && dart pub get && dart test
```

## Pack a spike patch

```bash
./scripts/pack_spike_patch.sh ios arm64
# writes /tmp/spike.bc and /tmp/spike.fitzingpatch
```

Upload `/tmp/spike.fitzingpatch` via admin CMS for end-to-end download tests.

## Build stock runner (sanity)

```bash
cd /Users/dnuel/Documents/fitzing_engine_spike
flutter run --release -d <physical-iphone-id> \
  --dart-define=FITZING_ENGINE_REVISION=425cfb54d01a9472b3e81d9e76fd63a4a44cfbcb
```

## Sync + build local engine (DBC3 UI interpreter)

```bash
./scripts/sync_engine.sh
./scripts/compile_spike_dbc.sh
./scripts/build_ios_local_engine.sh   # --dart-dynamic-modules; ends with gen_snapshot sync
# Android (same engine tree; do not ninja android while ios_release is building):
./scripts/build_android_local_engine.sh
```

After **any** Dart VM / overlay change that rebuilds `ios_release` /
`android_release` without a full `build_*_local_engine.sh`, run the matching:

```bash
./scripts/ensure_ios_gen_snapshots.sh
./scripts/ensure_android_gen_snapshots.sh
```

That keeps gen_snapshot on the same snapshot hash as the engine binary and
**correctly targeting** (iOS → `ios_arm64`; Android → under
`out/android_release/darwin-x64/gen_snapshot`). Skipping it → launch abort
(`Wrong full snapshot version`).

Engine root on this machine:
`~/Documents/fitzing_flutter_engine/src/flutter/engine/src`

### iOS local-engine run

```bash
flutter run --release -d <iphone-id> \
  --local-engine=ios_release \
  --local-engine-host=host_release_arm64 \
  --local-engine-src-path=$HOME/Documents/fitzing_flutter_engine/src/flutter/engine/src \
  --dart-define=FITZING_ENGINE_REVISION=425cfb54d01a9472b3e81d9e76fd63a4a44cfbcb \
  --dart-define=FITZING_SPIKE_AUTO_APPLY=true
```

### Android local-engine run

Stock FZBC first (no custom engine), then local-engine when `android_release`
exists:

```bash
# 1) Stock release sanity (Dart FZBC interpreter in packages/fitzing_patch_runtime)
flutter run --release -d <android-device-id> \
  --dart-define=FITZING_ENGINE_REVISION=425cfb54d01a9472b3e81d9e76fd63a4a44cfbcb \
  --dart-define=FITZING_SPIKE_AUTO_APPLY=true

# 2) Custom engine (FZBC cold-start + DBC3 root-isolate hook)
flutter run --release -d <android-device-id> \
  --local-engine=android_release \
  --local-engine-host=host_release_arm64 \
  --local-engine-src-path=$HOME/Documents/fitzing_flutter_engine/src/flutter/engine/src \
  --dart-define=FITZING_ENGINE_REVISION=425cfb54d01a9472b3e81d9e76fd63a4a44cfbcb \
  --dart-define=FITZING_SPIKE_AUTO_APPLY=true
```

UI proof: after staging `assets/spike.fitzingdbc`, cold-start logs
`[Fitzing] DBC applied title=…` and the spike `Text` shows that string.

Linker attach stays **off** (`FITZING_ENABLE_LINKER_ATTACH=0`); see mobile
`docs/ota/LINKER.md`.

## Device checklist

### iOS

- [x] Physical iPhone connected (not Simulator) — Daniel's iPhone
- [x] Packed `/tmp/spike.fitzingpatch` + `assets/spike.fitzingpatch`
- [x] Runner launches (profile AOT, 2026-11-04)
- [x] Auto Stage+Apply → `FITZING_SPIKE_GATE_PASS value=42`
- [x] No JIT / executable-memory failure in device logs
- [x] `SpikeStatus.interpreterProvedOnDevice` default `true`

### Android

- [ ] Physical Android device (or emulator) for stock FZBC gate
- [ ] `./scripts/build_android_local_engine.sh` → `out/android_release`
- [ ] `flutter run --release --local-engine=android_release …`
- [ ] Cold-start logcat: `[Fitzing] cold-start apply OK` + DBC title file
