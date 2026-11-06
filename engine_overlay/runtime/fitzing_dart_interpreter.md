# Fitzing Dart VM interpreter (engine fork)

## Status

- **FZBC1** C++ interpreter: `shell/platform/fitzing/fzbc_interpreter.*` (JIT-free; ship gate proved on device).
- **Cold-start FZBC (iOS)**: `createShell` → `FitzingTryApplyStagedPatchOnIOS()`.
- **Cold-start FZBC (Android)**: `android_shell_holder` before `Shell::Create` → `FitzingTryApplyStagedPatchOnAndroid()` (storage root from `FlutterMain::Init` / `appStoragePath`).
- **Dart DBC3 interpreter**: wired via `DART_DYNAMIC_MODULES` + `root_isolate_create_callback` → `FitzingOnRootIsolateCreated()` → `Dart_LoadLibraryFromBytecode`.

## Layout after `scripts/sync_engine.sh` + overlay

```
$FITZING_ENGINE_ROOT/src/flutter/engine/src/flutter/
  shell/platform/fitzing/          # overlay (FZBC + DBC loader)
  third_party/dart/                # interpreter behind DART_DYNAMIC_MODULES
```

## Goal

1. Before shell: apply FZPATCH1 / FZBC if staged.
2. When root isolate is current: if `staged.fitzingdbc` (DBC3) exists → load + invoke `patchedTitle()` → write `fitzing_patched_title.txt`.
3. Spike UI reads that file into a `Text` widget (acceptance: string changes via patch).
4. Later: linker maps changed AOT functions onto bytecode (see mobile `docs/ota/LINKER.md`).

## Build

```bash
./scripts/sync_engine.sh
./scripts/compile_spike_dbc.sh
./scripts/build_ios_local_engine.sh       # --dart-dynamic-modules + ensure_ios_gen_snapshots
./scripts/build_android_local_engine.sh   # same flags; ensure_android_gen_snapshots
# After incremental VM/ninja only:
./scripts/ensure_ios_gen_snapshots.sh
./scripts/ensure_android_gen_snapshots.sh
```

Linker: `FITZING_ENABLE_LINKER_ATTACH` in `fitzing_dart_module.cc` (default 0).

## Device proof

```bash
# iOS
flutter run --release -d <iphone> \
  --local-engine=ios_release \
  --local-engine-host=host_release_arm64 \
  --local-engine-src-path=$FITZING_ENGINE_ROOT/src/flutter/engine/src \
  --dart-define=FITZING_SPIKE_AUTO_APPLY=true

# Android
flutter run --release -d <android> \
  --local-engine=android_release \
  --local-engine-host=host_release_arm64 \
  --local-engine-src-path=$FITZING_ENGINE_ROOT/src/flutter/engine/src \
  --dart-define=FITZING_SPIKE_AUTO_APPLY=true
```

1. First launch: stages FZPATCH + DBC; FZBC → 42; DBC may apply same launch if isolate callback runs after stage (usually needs **2nd cold start** after DBC is on disk).
2. Console / logcat: `[Fitzing] DBC applied title="Hello from DBC patch"`.
3. UI `Text` shows that string instead of `baseline title`.

## Acceptance

FZBC gate + one Flutter `Text` string changed via DBC3 patch on a physical
iPhone (proved) and Android device (hooks landed; build `android_release`).
