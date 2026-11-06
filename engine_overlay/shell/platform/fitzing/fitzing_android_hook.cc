// Android Fitzing cold-start + root-isolate hooks (spike + product apps).
#include "flutter/shell/platform/fitzing/fitzing_isolate_hook.h"

#include "flutter/shell/platform/fitzing/fitzing_dart_module.h"

#include <android/log.h>

#include <atomic>
#include <cstdarg>
#include <cstdio>
#include <mutex>
#include <string>
#include <vector>

#include <sys/stat.h>
#include <unistd.h>

namespace {

constexpr const char* kLogTag = "Fitzing";
constexpr const char* kExpectedEngine =
    "425cfb54d01a9472b3e81d9e76fd63a4a44cfbcb";

// path_provider Application Support ≈ Context.getFilesDir() ≈ appStoragePath.
constexpr const char* kPackageIds[] = {
    "com.fitzing.fitzing_engine_spike",
    "com.example.fitzing_mobile_app",
};

std::atomic_flag g_fzbc_once = ATOMIC_FLAG_INIT;
std::atomic_flag g_dbc_once = ATOMIC_FLAG_INIT;

std::mutex g_storage_mu;
std::string g_storage_root;

bool PathExists(const std::string& path) {
  struct stat st {};
  return ::stat(path.c_str(), &st) == 0;
}

void LogI(const char* fmt, ...) {
  va_list args;
  va_start(args, fmt);
  __android_log_vprint(ANDROID_LOG_INFO, kLogTag, fmt, args);
  va_end(args);
}

void AddUnique(std::vector<std::string>* roots, const std::string& path) {
  if (path.empty()) {
    return;
  }
  for (const auto& existing : *roots) {
    if (existing == path) {
      return;
    }
  }
  roots->push_back(path);
}

// Probe filesDir (appStoragePath), optional package subdir, and known package
// files paths so spike/product staging works even before SetStorageRoot.
std::vector<std::string> SupportRoots() {
  std::vector<std::string> roots;
  std::string stored;
  {
    std::lock_guard<std::mutex> lock(g_storage_mu);
    stored = g_storage_root;
  }
  AddUnique(&roots, stored);
  if (!stored.empty()) {
    // Rare: path_provider-style package subfolder under filesDir.
    for (const char* pkg : kPackageIds) {
      AddUnique(&roots, stored + "/" + pkg);
    }
  }
  for (const char* pkg : kPackageIds) {
    AddUnique(&roots, std::string("/data/user/0/") + pkg + "/files");
    AddUnique(&roots, std::string("/data/data/") + pkg + "/files");
  }
  return roots;
}

}  // namespace

extern "C" void FitzingAndroidSetStorageRoot(const char* path) {
  if (!path || !*path) {
    return;
  }
  std::lock_guard<std::mutex> lock(g_storage_mu);
  g_storage_root = path;
  LogI("storage root set to %s", path);
}

extern "C" void FitzingTryApplyStagedPatchOnAndroid() {
  if (g_fzbc_once.test_and_set()) {
    return;
  }
  const auto roots = SupportRoots();
  if (roots.empty()) {
    LogI("no storage roots to probe for staged.fitzingpatch");
    return;
  }
  for (const auto& root : roots) {
    const std::string path = root + "/staged.fitzingpatch";
    if (!PathExists(path)) {
      continue;
    }
    LogI("trying staged patch at %s", path.c_str());
    const bool ok =
        fitzing::TryApplyStagedPatchAtColdStart(path.c_str(), kExpectedEngine);
    LogI("cold-start apply %s", ok ? "OK" : "FAILED");
    return;
  }
  LogI("no staged.fitzingpatch under %s", roots.front().c_str());
}

extern "C" void FitzingOnRootIsolateCreated() {
  if (g_dbc_once.test_and_set()) {
    return;
  }
  const auto roots = SupportRoots();
  for (const auto& root : roots) {
    const std::string dbc = root + "/staged.fitzingdbc";
    if (!PathExists(dbc)) {
      continue;
    }
    const std::string title_out = root + "/fitzing_patched_title.txt";
    const std::string link = root + "/staged.fitzinglink";
    LogI("loading Dart bytecode %s (link map %s)", dbc.c_str(),
         PathExists(link) ? "present" : "MISSING");
    std::string err;
    const bool ok = fitzing::TryLoadStagedDartBytecode(dbc.c_str(),
                                                      title_out.c_str(), &err);
    const std::string err_file = root + "/fitzing_dbc_error.txt";
    if (ok) {
      ::unlink(err_file.c_str());
      LogI("Dart bytecode apply OK");
    } else {
      FILE* f = ::fopen(err_file.c_str(), "w");
      if (f) {
        const char* detail = err.empty() ? "(no detail)" : err.c_str();
        std::fputs(detail, f);
        std::fclose(f);
      }
      LogI("Dart bytecode apply FAILED: %s",
           err.empty() ? "(no detail)" : err.c_str());
    }
    return;
  }
  LogI("no staged.fitzingdbc (UI interpreter idle)");
}
