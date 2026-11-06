// Cold-start hooks: FZBC before shell; DBC3 when root isolate is current.
#ifndef FLUTTER_SHELL_PLATFORM_FITZING_ISOLATE_HOOK_H_
#define FLUTTER_SHELL_PLATFORM_FITZING_ISOLATE_HOOK_H_

namespace fitzing {

// Loads staged.fitzingpatch (FZPATCH1), verifies optionally, runs FZBC.
// Returns true when a patch was found and applied successfully.
// Does not allocate executable pages (App Store–safe path for FZBC).
bool TryApplyStagedPatchAtColdStart(const char* staged_path,
                                    const char* expected_engine);

}  // namespace fitzing

// iOS ObjC++ entry points (also declared for FlutterDartProject / FlutterEngine).
extern "C" void FitzingTryApplyStagedPatchOnIOS();

// Android C++ entry points (flutter_main.cc / android_shell_holder.cc).
// Record appStoragePath (≈ filesDir / path_provider Application Support).
extern "C" void FitzingAndroidSetStorageRoot(const char* path);
extern "C" void FitzingTryApplyStagedPatchOnAndroid();

// Shared DBC3 hook name — defined per-platform (ios .mm / android .cc).
extern "C" void FitzingOnRootIsolateCreated();

#endif  // FLUTTER_SHELL_PLATFORM_FITZING_ISOLATE_HOOK_H_
