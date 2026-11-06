// Copyright 2026 FitZing. JIT-free FZBC1 interpreter for OTA spike / engine fork.
// No executable pages — walks bytecode as data only.

#ifndef FLUTTER_SHELL_PLATFORM_FITZING_FZBC_INTERPRETER_H_
#define FLUTTER_SHELL_PLATFORM_FITZING_FZBC_INTERPRETER_H_

#include <cstdint>
#include <string>
#include <vector>

namespace fitzing {

struct FzbcResult {
  bool ok = false;
  int64_t value = 0;
  std::string error;
};

// Parse + run FZBC1 (magic "FZBC1"). Returns RET value.
FzbcResult RunFzbc(const uint8_t* data, size_t len);

// Expected spike answer used by device gate.
constexpr int64_t kFzbcSpikeAnswer = 42;

}  // namespace fitzing

#endif  // FLUTTER_SHELL_PLATFORM_FITZING_FZBC_INTERPRETER_H_
