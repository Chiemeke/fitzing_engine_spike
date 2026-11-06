#include "flutter/shell/platform/fitzing/fzbc_interpreter.h"

#include <cstring>

namespace fitzing {
namespace {

constexpr uint8_t kMagic[] = {'F', 'Z', 'B', 'C', '1'};
constexpr uint8_t kOpHalt = 0x00;
constexpr uint8_t kOpConstI64 = 0x01;
constexpr uint8_t kOpAdd = 0x02;
constexpr uint8_t kOpSub = 0x03;
constexpr uint8_t kOpMul = 0x04;
constexpr uint8_t kOpRet = 0x05;
constexpr uint8_t kOpDup = 0x06;
constexpr uint8_t kOpDrop = 0x07;

int64_t ReadI64LE(const uint8_t* p) {
  uint64_t v = 0;
  for (int i = 0; i < 8; i++) {
    v |= (uint64_t)p[i] << (8 * i);
  }
  return static_cast<int64_t>(v);
}

uint32_t ReadU32LE(const uint8_t* p) {
  return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) |
         ((uint32_t)p[3] << 24);
}

}  // namespace

FzbcResult RunFzbc(const uint8_t* data, size_t len) {
  FzbcResult out;
  if (len < 5 + 1 + 1 + 2 + 4) {
    out.error = "FZBC truncated header";
    return out;
  }
  if (std::memcmp(data, kMagic, 5) != 0) {
    out.error = "Invalid FZBC magic";
    return out;
  }
  size_t o = 5;
  const uint8_t version = data[o++];
  if (version != 1) {
    out.error = "Unsupported FZBC version";
    return out;
  }
  const uint8_t argc = data[o++];
  o += 2;  // reserved
  if (argc != 0) {
    out.error = "FZBC argc must be 0 for spike";
    return out;
  }
  if (o + 4 > len) {
    out.error = "FZBC truncated code length";
    return out;
  }
  const uint32_t code_len = ReadU32LE(data + o);
  o += 4;
  if (o + code_len > len) {
    out.error = "FZBC truncated code";
    return out;
  }
  const uint8_t* code = data + o;
  size_t ip = 0;
  std::vector<int64_t> stack;
  stack.reserve(16);

  auto pop = [&](int64_t* v) -> bool {
    if (stack.empty()) {
      return false;
    }
    *v = stack.back();
    stack.pop_back();
    return true;
  };

  while (ip < code_len) {
    const uint8_t op = code[ip++];
    switch (op) {
      case kOpHalt:
        out.error = "FZBC halted without RET";
        return out;
      case kOpConstI64:
        if (ip + 8 > code_len) {
          out.error = "CONST_I64 truncated";
          return out;
        }
        stack.push_back(ReadI64LE(code + ip));
        ip += 8;
        break;
      case kOpAdd: {
        int64_t b, a;
        if (!pop(&b) || !pop(&a)) {
          out.error = "stack underflow";
          return out;
        }
        stack.push_back(a + b);
        break;
      }
      case kOpSub: {
        int64_t b, a;
        if (!pop(&b) || !pop(&a)) {
          out.error = "stack underflow";
          return out;
        }
        stack.push_back(a - b);
        break;
      }
      case kOpMul: {
        int64_t b, a;
        if (!pop(&b) || !pop(&a)) {
          out.error = "stack underflow";
          return out;
        }
        stack.push_back(a * b);
        break;
      }
      case kOpRet: {
        int64_t v;
        if (!pop(&v)) {
          out.error = "RET underflow";
          return out;
        }
        out.ok = true;
        out.value = v;
        return out;
      }
      case kOpDup:
        if (stack.empty()) {
          out.error = "DUP underflow";
          return out;
        }
        stack.push_back(stack.back());
        break;
      case kOpDrop: {
        int64_t unused;
        if (!pop(&unused)) {
          out.error = "DROP underflow";
          return out;
        }
        break;
      }
      default:
        out.error = "Unknown FZBC opcode";
        return out;
    }
  }
  out.error = "FZBC fell off end without RET";
  return out;
}

}  // namespace fitzing
