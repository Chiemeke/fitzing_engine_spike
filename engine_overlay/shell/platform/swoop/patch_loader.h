// Cold-start loader: verify FZPATCH1 + ed25519, hand bytecode to FZBC / Dart VM.
#ifndef FLUTTER_SHELL_PLATFORM_SWOOP_PATCH_LOADER_H_
#define FLUTTER_SHELL_PLATFORM_SWOOP_PATCH_LOADER_H_

#include <cstdint>
#include <string>
#include <vector>

#include "flutter/shell/platform/swoop/fzbc_interpreter.h"

namespace swoop {

struct PatchLoadResult {
  bool ok = false;
  FzbcResult fzbc;
  std::string engine_revision;
  std::string app_version;
  std::string error;
};

// Parse FZPATCH1 header, optionally verify ed25519 (when public_key_32 != null).
// Runs FZBC over the bytecode section. Does not allocate executable memory.
PatchLoadResult LoadAndRunFzpatch(const uint8_t* data,
                                  size_t len,
                                  const uint8_t* public_key_32,
                                  const char* expected_engine_revision);

}  // namespace swoop

#endif  // FLUTTER_SHELL_PLATFORM_SWOOP_PATCH_LOADER_H_
