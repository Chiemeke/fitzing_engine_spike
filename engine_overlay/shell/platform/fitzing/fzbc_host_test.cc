// Host-side smoke test (no full engine). Build:
//   c++ -std=c++17 -I. fzbc_interpreter.cc fzbc_host_test.cc -o /tmp/fzbc_test
//   /tmp/fzbc_test
#include "fzbc_interpreter.h"

#include <cstdio>
#include <cstdint>
#include <vector>

static std::vector<uint8_t> EmitSpike() {
  // CONST 42; RET
  std::vector<uint8_t> body = {0x01};
  const int64_t v = 42;
  for (int i = 0; i < 8; i++) {
    body.push_back(static_cast<uint8_t>((v >> (8 * i)) & 0xff));
  }
  body.push_back(0x05);  // RET

  std::vector<uint8_t> out = {'F', 'Z', 'B', 'C', '1', 1, 0, 0, 0};
  const uint32_t n = static_cast<uint32_t>(body.size());
  out.push_back(n & 0xff);
  out.push_back((n >> 8) & 0xff);
  out.push_back((n >> 16) & 0xff);
  out.push_back((n >> 24) & 0xff);
  out.insert(out.end(), body.begin(), body.end());
  return out;
}

int main() {
  auto bytes = EmitSpike();
  auto r = fitzing::RunFzbc(bytes.data(), bytes.size());
  if (!r.ok || r.value != fitzing::kFzbcSpikeAnswer) {
    std::fprintf(stderr, "FAIL ok=%d value=%lld err=%s\n", r.ok,
                 (long long)r.value, r.error.c_str());
    return 1;
  }
  std::printf("FZBC_HOST_PASS value=%lld\n", (long long)r.value);
  return 0;
}
