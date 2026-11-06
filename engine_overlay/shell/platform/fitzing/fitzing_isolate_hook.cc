// Hook stub: call from DartIsolate::Create / Run before isolate entry.
// When a staged FZPATCH exists, cold-start loads it and runs FZBC (later: Dart IR).

#include "flutter/shell/platform/fitzing/fitzing_isolate_hook.h"

#include "flutter/shell/platform/fitzing/patch_loader.h"

#include <cstdio>
#include <fstream>
#include <vector>

#if defined(__APPLE__)
#include <os/log.h>
#endif

namespace fitzing {
namespace {
void PatchLog(const char* msg) {
#if defined(__APPLE__)
  os_log(os_log_create("com.fitzing.engine", "patch"), "%{public}s", msg);
#else
  std::fprintf(stderr, "%s\n", msg);
#endif
}
}  // namespace

bool TryApplyStagedPatchAtColdStart(const char* staged_path,
                                    const char* expected_engine) {
  if (!staged_path) {
    return false;
  }
  std::ifstream in(staged_path, std::ios::binary);
  if (!in) {
    return false;
  }
  std::vector<uint8_t> buf((std::istreambuf_iterator<char>(in)),
                           std::istreambuf_iterator<char>());
  if (buf.empty()) {
    return false;
  }
  const auto result =
      LoadAndRunFzpatch(buf.data(), buf.size(), nullptr, expected_engine);
  if (!result.ok) {
    char line[512];
    std::snprintf(line, sizeof(line), "[Fitzing] patch apply failed: %s",
                  result.error.c_str());
    PatchLog(line);
    return false;
  }
  char line[512];
  std::snprintf(line, sizeof(line),
                "[Fitzing] FZBC applied value=%lld engine=%s version=%s",
                (long long)result.fzbc.value, result.engine_revision.c_str(),
                result.app_version.c_str());
  PatchLog(line);
  return true;
}

}  // namespace fitzing
