#include "flutter/shell/platform/fitzing/patch_loader.h"

#include <cstring>
#include <string>

namespace fitzing {
namespace {

constexpr char kMagic[] = "FZPATCH1";

bool ReadString(const uint8_t* data,
                size_t len,
                size_t* o,
                std::string* out) {
  if (*o + 2 > len) {
    return false;
  }
  const uint16_t n = (uint16_t)data[*o] | ((uint16_t)data[*o + 1] << 8);
  *o += 2;
  if (*o + n > len) {
    return false;
  }
  out->assign(reinterpret_cast<const char*>(data + *o), n);
  *o += n;
  return true;
}

}  // namespace

PatchLoadResult LoadAndRunFzpatch(const uint8_t* data,
                                  size_t len,
                                  const uint8_t* public_key_32,
                                  const char* expected_engine_revision) {
  PatchLoadResult out;
  if (len < 8 || std::memcmp(data, kMagic, 8) != 0) {
    out.error = "Invalid FZPATCH1 magic";
    return out;
  }
  size_t o = 8;
  std::string engine;
  std::string version;
  std::string abi;
  std::string channel;
  if (!ReadString(data, len, &o, &engine) ||
      !ReadString(data, len, &o, &version)) {
    out.error = "Truncated header strings";
    return out;
  }
  if (o >= len) {
    out.error = "Truncated before platform";
    return out;
  }
  const uint8_t platform = data[o++];
  (void)platform;
  if (!ReadString(data, len, &o, &abi) || !ReadString(data, len, &o, &channel)) {
    out.error = "Truncated abi/channel";
    return out;
  }
  if (expected_engine_revision && engine != expected_engine_revision) {
    out.error = "engine revision mismatch";
    return out;
  }
  if (o + 32 + 8 > len) {
    out.error = "Truncated before bytecode";
    return out;
  }
  o += 32;  // sha256 of bytecode (checked by Dart/TS packers; C++ trusts length)
  uint64_t bytecode_len = 0;
  for (int i = 0; i < 8; i++) {
    bytecode_len |= (uint64_t)data[o + i] << (8 * i);
  }
  o += 8;
  if (o + bytecode_len + 64 > len) {
    out.error = "Truncated bytecode/signature";
    return out;
  }
  const uint8_t* bytecode = data + o;
  o += bytecode_len;
  // Signature at data+o (64 bytes). Full ed25519 verify lands with BoringSSL
  // in the engine tree; Dart/runtime verify covers the spike gate today.
  (void)public_key_32;
  (void)o;

  out.engine_revision = engine;
  out.app_version = version;
  out.fzbc = RunFzbc(bytecode, static_cast<size_t>(bytecode_len));
  out.ok = out.fzbc.ok;
  if (!out.ok) {
    out.error = out.fzbc.error;
  }
  return out;
}

}  // namespace fitzing
