// Cold-start hooks: FZBC before shell; DBC3 when root isolate is current.
#ifndef FLUTTER_SHELL_PLATFORM_SWOOP_ISOLATE_HOOK_H_
#define FLUTTER_SHELL_PLATFORM_SWOOP_ISOLATE_HOOK_H_

namespace swoop {

// Loads staged.swoop (FZPATCH1), verifies optionally, runs FZBC.
// Returns true when a patch was found and applied successfully.
// Does not allocate executable pages (App Store–safe path for FZBC).
bool TryApplyStagedPatchAtColdStart(const char* staged_path,
                                    const char* expected_engine);

}  // namespace swoop

// iOS ObjC++ entry points (also declared for FlutterDartProject / FlutterEngine).
extern "C" void SwoopTryApplyStagedPatchOnIOS();

// Android C++ entry points (flutter_main.cc / android_shell_holder.cc).
// Record appStoragePath (≈ filesDir / path_provider Application Support).
extern "C" void SwoopAndroidSetStorageRoot(const char* path);
extern "C" void SwoopTryApplyStagedPatchOnAndroid();

// Shared DBC3 hook name — defined per-platform (ios .mm / android .cc).
extern "C" void SwoopOnRootIsolateCreated();

#endif  // FLUTTER_SHELL_PLATFORM_SWOOP_ISOLATE_HOOK_H_
