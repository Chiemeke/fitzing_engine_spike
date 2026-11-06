# Overlay note — engine source patches

`scripts/apply_engine_overlay_patches.py` runs after `rsync` of
`engine_overlay/` from both `sync_engine.sh` and `build_ios_local_engine.sh`.
It is idempotent.

## `shell/platform/BUILD.gn`

Ensure the platform group pulls Fitzing:

```gn
group("platform") {
  if (is_mac || is_ios) {
    deps = [
      "darwin",
      "fitzing",
    ]
  } else if (is_android) {
    deps = [
      "android",
      "fitzing",
    ]
  }
}
```

Target: `shell/platform/fitzing/BUILD.gn` (`source_set("fitzing")`).

## `shell/platform/darwin/ios/BUILD.gn`

`create_flutter_framework_dylib` must depend on
`//flutter/shell/platform/fitzing` so the hook is not dead-stripped from
`Flutter.framework`.

## `shell/platform/android/BUILD.gn`

`shared_library("flutter_shell_native")` (libflutter.so) must
`deps += [ "//flutter/shell/platform/fitzing" ]` — the platform group alone
does not link the hook into the Android shared library.

## `FlutterEngine.mm` cold-start hook

Default iOS apps use `FlutterViewController` → `createShell` (not
`runWithEntrypoint`). The patcher:

1. Declares `extern "C" void FitzingTryApplyStagedPatchOnIOS();`
2. Calls it at the top of `-createShell:libraryURI:initialRoute:` (after the
   `_shell != nullptr` guard)
3. Removes any older duplicate call from `runWithEntrypoint`

## `FlutterDartProject.mm` isolate callback

Wires `settings.root_isolate_create_callback` → `FitzingOnRootIsolateCreated()`
so DBC3 can load with a current isolate (`Dart_LoadLibraryFromBytecode`).

## Android `flutter_main.cc` + `android_shell_holder.cc`

1. `FitzingAndroidSetStorageRoot(appStoragePath)` after cache path init
2. `settings.root_isolate_create_callback` → `FitzingOnRootIsolateCreated()`
   next to `enable_platform_isolates = true`
3. `FitzingTryApplyStagedPatchOnAndroid()` immediately before `Shell::Create`

## Build flag

`build_ios_local_engine.sh` / `build_android_local_engine.sh` pass
`--dart-dynamic-modules` so the Dart interpreter + InterpretCall stubs ship
in `ios_release` / `android_release`.
