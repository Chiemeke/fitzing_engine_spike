#include "flutter/shell/platform/fitzing/fitzing_dart_module.h"

#include <cstdarg>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <sstream>
#include <string>
#include <vector>

#if defined(__ANDROID__)
#include <android/log.h>
#elif defined(__APPLE__)
#include <os/log.h>
#endif

#include "third_party/dart/runtime/include/dart_api.h"

// AttachBytecode from DBC onto AOT Functions, then invoke via Dart_Invoke
// (no Dart tear-offs — those abort under DART_DYNAMIC_MODULES + AOT).
#ifndef FITZING_ENABLE_LINKER_ATTACH
#define FITZING_ENABLE_LINKER_ATTACH 1
#endif

namespace fitzing {
namespace {

#if defined(__ANDROID__)
void FitzLog(const char* fmt, ...) {
  va_list args;
  va_start(args, fmt);
  __android_log_vprint(ANDROID_LOG_INFO, "Fitzing", fmt, args);
  va_end(args);
}
#elif defined(__APPLE__)
// stderr is invisible to idevicesyslog; os_log shows as [Fitzing] in device logs.
void FitzLog(const char* fmt, ...) {
  char buf[2048];
  va_list args;
  va_start(args, fmt);
  std::vsnprintf(buf, sizeof(buf), fmt, args);
  va_end(args);
  size_t n = std::strlen(buf);
  while (n > 0 && (buf[n - 1] == '\n' || buf[n - 1] == '\r')) {
    buf[--n] = '\0';
  }
  os_log_t log = os_log_create("com.fitzing.engine", "linker");
  os_log(log, "%{public}s", buf);
}
#else
void FitzLog(const char* fmt, ...) {
  va_list args;
  va_start(args, fmt);
  std::vfprintf(stderr, fmt, args);
  va_end(args);
}
#endif

struct LinkBinding {
  std::string aot_lib_uri;
  std::string aot_fn;
  std::string dbc_fn;
};

void Fail(std::string* error_out, const std::string& msg) {
  FitzLog("[Fitzing] %s\n", msg.c_str());
  if (error_out) {
    *error_out = msg;
  }
}

bool WriteFile(const char* path, const std::string& contents) {
  if (!path) {
    return false;
  }
  std::ofstream out(path, std::ios::binary | std::ios::trunc);
  if (!out) {
    return false;
  }
  out.write(contents.data(), static_cast<std::streamsize>(contents.size()));
  return static_cast<bool>(out);
}

std::string HandleError(Dart_Handle handle) {
  if (!Dart_IsError(handle)) {
    return {};
  }
  const char* msg = Dart_GetError(handle);
  return msg ? msg : "unknown Dart error";
}

bool IsDbc3(const std::vector<uint8_t>& buf) {
  return buf.size() >= 4 && buf[0] == 0x33 && buf[1] == 0x43 &&
         buf[2] == 0x42 && buf[3] == 0x44;
}

void FreePeer(void* /*isolate_callback_data*/, void* peer) {
  std::free(peer);
}

Dart_Handle LookupLibrary(const char* uri) {
  Dart_Handle name = Dart_NewStringFromCString(uri);
  Dart_Handle lib = Dart_LookupLibrary(name);
  if (!Dart_IsError(lib) && !Dart_IsNull(lib)) {
    return lib;
  }
  return Dart_Null();
}

Dart_Handle LookupSpikeDbcLibrary() {
  static const char* kUris[] = {
      "package:spike_dbc/spike_dbc.dart",
      "package:fitzing/core/ota/fitzing_ota_dbc.dart",
  };
  for (const char* uri : kUris) {
    Dart_Handle lib = LookupLibrary(uri);
    if (!Dart_IsNull(lib)) {
      return lib;
    }
  }
  return Dart_Null();
}

// Supports top-level "fn" or instance/static "Class.method" (last '.' splits).
Dart_Handle LookupFunction(Dart_Handle lib, const char* name) {
  if (!name || !*name) {
    return Dart_Null();
  }
  const char* dot = std::strrchr(name, '.');
  if (dot != nullptr && dot != name && dot[1] != '\0') {
    const std::string class_name(name, static_cast<size_t>(dot - name));
    const char* method = dot + 1;
    Dart_Handle via_class = Dart_ClassLookupFunction(
        lib, Dart_NewStringFromCString(class_name.c_str()),
        Dart_NewStringFromCString(method));
    if (!Dart_IsError(via_class) && !Dart_IsNull(via_class) &&
        Dart_IsFunction(via_class)) {
      FitzLog("[Fitzing] linker ClassLookupFunction(%s.%s) OK\n",
              class_name.c_str(), method);
      return via_class;
    }
    if (Dart_IsError(via_class)) {
      FitzLog("[Fitzing] linker ClassLookupFunction(%s.%s): %s\n",
              class_name.c_str(), method, Dart_GetError(via_class));
    } else {
      FitzLog("[Fitzing] linker ClassLookupFunction(%s.%s): null\n",
              class_name.c_str(), method);
    }
    // Fall through to top-level lookup with the full token (unlikely).
  }

  Dart_Handle via_lookup = Dart_LibraryLookupFunction(
      lib, Dart_NewStringFromCString(name));
  if (!Dart_IsError(via_lookup) && !Dart_IsNull(via_lookup) &&
      Dart_IsFunction(via_lookup)) {
    return via_lookup;
  }
  if (Dart_IsError(via_lookup)) {
    FitzLog("[Fitzing] linker LibraryLookupFunction(%s): %s\n", name,
            Dart_GetError(via_lookup));
  }

  Dart_Handle field = Dart_GetField(lib, Dart_NewStringFromCString(name));
  if (Dart_IsError(field) || Dart_IsNull(field)) {
    return Dart_Null();
  }
  if (Dart_IsFunction(field)) {
    return field;
  }
  if (Dart_IsClosure(field)) {
    Dart_Handle fun = Dart_ClosureFunction(field);
    if (!Dart_IsError(fun) && Dart_IsFunction(fun)) {
      return fun;
    }
  }
  return Dart_Null();
}

Dart_Handle InvokeTitle(Dart_Handle lib) {
  static const char* kNames[] = {"patchedTitle", "main", "fitzingOtaTitle"};
  for (const char* n : kNames) {
    Dart_Handle result =
        Dart_Invoke(lib, Dart_NewStringFromCString(n), 0, nullptr);
    if (!Dart_IsError(result) && Dart_IsString(result)) {
      return result;
    }
  }
  return Dart_NewApiError("no title entry returned String");
}

// staged.fitzinglink lines: aot_lib_uri|aot_fn|dbc_fn  (# comments / blanks ok)
// aot_fn / dbc_fn may be top-level ("fn") or Class.method ("Foo.build").
std::vector<LinkBinding> LoadLinkMap(const char* link_path) {
  std::vector<LinkBinding> out;
  if (!link_path) {
    return out;
  }
  std::ifstream in(link_path);
  if (!in) {
    return out;
  }
  std::string line;
  while (std::getline(in, line)) {
    while (!line.empty() && (line.back() == '\r' || line.back() == ' ')) {
      line.pop_back();
    }
    if (line.empty() || line[0] == '#') {
      continue;
    }
    const size_t p1 = line.find('|');
    const size_t p2 = p1 == std::string::npos ? std::string::npos
                                              : line.find('|', p1 + 1);
    if (p1 == std::string::npos || p2 == std::string::npos) {
      FitzLog("[Fitzing] linker bad map line: %s\n", line.c_str());
      continue;
    }
    LinkBinding b;
    b.aot_lib_uri = line.substr(0, p1);
    b.aot_fn = line.substr(p1 + 1, p2 - p1 - 1);
    b.dbc_fn = line.substr(p2 + 1);
    if (!b.aot_lib_uri.empty() && !b.aot_fn.empty() && !b.dbc_fn.empty()) {
      out.push_back(std::move(b));
    }
  }
  return out;
}

std::vector<LinkBinding> DefaultSpikeBindings() {
  return {
      {"package:fitzing_engine_spike/main.dart", "spikeTitle", "patchedTitle"},
      {"package:fitzing_engine_spike/main.dart", "spikeSubtitle",
       "patchedSubtitle"},
      {"package:fitzing_engine_spike/main.dart", "SpikeInstanceAnchor.describe",
       "SpikeInstancePatch.describe"},
  };
}

std::vector<LinkBinding> DefaultProductBindings() {
  return {
      {"package:fitzing/core/ota/fitzing_ota_anchor.dart", "fitzingOtaTitle",
       "patchedTitle"},
      {"package:fitzing/core/ota/fitzing_ota_anchor.dart", "fitzingOtaSubtitle",
       "patchedSubtitle"},
      {"package:fitzing/core/ota/ota_instance_anchor.dart",
       "OtaInstanceAnchor.build", "OtaInstancePatch.build"},
  };
}

#if FITZING_ENABLE_LINKER_ATTACH
// Resolve AOT Function by URI, then by scanning loaded libraries (non-entry
// / late-loaded product libs often miss Dart_LookupLibrary at isolate start).
bool ResolveAotTarget(const LinkBinding& b,
                      Dart_Handle* out_lib,
                      Dart_Handle* out_fn) {
  Dart_Handle aot_lib = LookupLibrary(b.aot_lib_uri.c_str());
  if (!Dart_IsNull(aot_lib) && !Dart_IsError(aot_lib)) {
    Dart_Handle target = LookupFunction(aot_lib, b.aot_fn.c_str());
    if (!Dart_IsNull(target)) {
      *out_lib = aot_lib;
      *out_fn = target;
      return true;
    }
    FitzLog("[Fitzing] linker URI lib ok but fn miss %s in %s\n",
            b.aot_fn.c_str(), b.aot_lib_uri.c_str());
  } else {
    FitzLog("[Fitzing] linker URI lib miss %s — scanning loaded libs\n",
            b.aot_lib_uri.c_str());
  }

  Dart_Handle libs = Dart_GetLoadedLibraries();
  if (Dart_IsError(libs) || Dart_IsNull(libs)) {
    FitzLog("[Fitzing] linker GetLoadedLibraries failed\n");
    return false;
  }
  intptr_t len = 0;
  if (Dart_IsError(Dart_ListLength(libs, &len))) {
    return false;
  }
  FitzLog("[Fitzing] linker loaded libs count=%ld\n", (long)len);
  for (intptr_t i = 0; i < len; ++i) {
    Dart_Handle lib = Dart_ListGetAt(libs, i);
    Dart_Handle url_h = Dart_LibraryUrl(lib);
    const char* url_c = nullptr;
    if (!Dart_IsError(url_h) && !Dart_IsNull(url_h) &&
        !Dart_IsError(Dart_StringToCString(url_h, &url_c)) && url_c) {
      if (strstr(url_c, "fitzing") != nullptr ||
          strstr(url_c, "activity") != nullptr ||
          strstr(url_c, "ota") != nullptr) {
        FitzLog("[Fitzing] linker loaded: %s\n", url_c);
      }
    }
  }
  const std::string want = b.aot_lib_uri;
  const size_t slash = want.find_last_of('/');
  const std::string leaf =
      slash == std::string::npos ? want : want.substr(slash + 1);
  // Prefer URI/leaf matches first, then any lib that owns the function name.
  for (int pass = 0; pass < 2; ++pass) {
    for (intptr_t i = 0; i < len; ++i) {
      Dart_Handle lib = Dart_ListGetAt(libs, i);
      if (Dart_IsError(lib) || Dart_IsNull(lib)) {
        continue;
      }
      if (pass == 0) {
        Dart_Handle url_h = Dart_LibraryUrl(lib);
        const char* url_c = nullptr;
        if (Dart_IsError(url_h) || Dart_IsNull(url_h) ||
            Dart_IsError(Dart_StringToCString(url_h, &url_c)) || !url_c) {
          continue;
        }
        const std::string url(url_c);
        if (url != want && url.find(leaf) == std::string::npos) {
          continue;
        }
      }
      Dart_Handle target = LookupFunction(lib, b.aot_fn.c_str());
      if (!Dart_IsNull(target)) {
        FitzLog("[Fitzing] linker resolved %s via loaded lib scan (pass %d)\n",
                b.aot_fn.c_str(), pass);
        *out_lib = lib;
        *out_fn = target;
        return true;
      }
    }
  }
  return false;
}

bool AttachOne(Dart_Handle dbc_lib, const LinkBinding& b) {
  Dart_Handle aot_lib = Dart_Null();
  Dart_Handle target = Dart_Null();
  if (!ResolveAotTarget(b, &aot_lib, &target)) {
    FitzLog("[Fitzing] linker miss AOT fn %s (lib %s)\n", b.aot_fn.c_str(),
            b.aot_lib_uri.c_str());
    return false;
  }
  Dart_Handle source = LookupFunction(dbc_lib, b.dbc_fn.c_str());
  if (Dart_IsNull(source)) {
    FitzLog("[Fitzing] linker miss DBC fn %s\n", b.dbc_fn.c_str());
    return false;
  }
  Dart_Handle attached = Dart_FunctionAttachBytecodeFrom(target, source);
  if (Dart_IsError(attached)) {
    FitzLog("[Fitzing] linker AttachBytecode %s←%s: %s\n",
                 b.aot_fn.c_str(), b.dbc_fn.c_str(), Dart_GetError(attached));
    return false;
  }
  FitzLog("[Fitzing] linker AttachBytecode OK %s ← %s\n",
               b.aot_fn.c_str(), b.dbc_fn.c_str());
  return true;
}

// Apply all bindings; return String from first successful AOT invoke (or error).
Dart_Handle TryLinkerAttachAndInvoke(Dart_Handle dbc_lib,
                                     const char* link_map_path) {
  std::vector<LinkBinding> bindings = LoadLinkMap(link_map_path);
  if (bindings.empty()) {
    // Prefer product anchors if present, else spike defaults.
    Dart_Handle prod = LookupLibrary(
        "package:fitzing/core/ota/fitzing_ota_anchor.dart");
    if (!Dart_IsNull(prod)) {
      bindings = DefaultProductBindings();
    } else {
      bindings = DefaultSpikeBindings();
    }
  }

  int ok = 0;
  for (const LinkBinding& b : bindings) {
    if (AttachOne(dbc_lib, b)) {
      ++ok;
    }
  }
  if (ok == 0) {
    return Dart_NewApiError("linker: no bindings attached");
  }
  FitzLog("[Fitzing] linker attached %d/%zu bindings\n", ok,
               bindings.size());

  // Prove instance AttachBytecode via Dart_Invoke on a fresh receiver.
  // If this returns the DBC string but Dart call sites still show baseline,
  // the Function is patched and the bug is call-site binding (not attach).
  for (const LinkBinding& b : bindings) {
    const char* dot = std::strrchr(b.aot_fn.c_str(), '.');
    if (dot == nullptr || dot == b.aot_fn.c_str() || dot[1] == '\0') {
      continue;
    }
    const std::string class_name(b.aot_fn.c_str(),
                                 static_cast<size_t>(dot - b.aot_fn.c_str()));
    const char* method = dot + 1;
    Dart_Handle aot_lib = LookupLibrary(b.aot_lib_uri.c_str());
    if (Dart_IsNull(aot_lib) || Dart_IsError(aot_lib)) {
      aot_lib = Dart_RootLibrary();
    }
    // Sound null safety: use NonNullableType (Dart_GetType is legacy).
    Dart_Handle type = Dart_GetNonNullableType(
        aot_lib, Dart_NewStringFromCString(class_name.c_str()), 0, nullptr);
    if (Dart_IsError(type) || Dart_IsNull(type)) {
      FitzLog("[Fitzing] linker invoke-proof GetNonNullableType(%s): %s\n",
              class_name.c_str(),
              Dart_IsError(type) ? Dart_GetError(type) : "null");
      continue;
    }
    Dart_Handle receiver = Dart_New(type, Dart_Null(), 0, nullptr);
    if (Dart_IsError(receiver)) {
      FitzLog("[Fitzing] linker invoke-proof New(%s): %s\n", class_name.c_str(),
              Dart_GetError(receiver));
      continue;
    }
    Dart_Handle invoked =
        Dart_Invoke(receiver, Dart_NewStringFromCString(method), 0, nullptr);
    if (Dart_IsError(invoked)) {
      FitzLog("[Fitzing] linker invoke-proof %s: %s\n", b.aot_fn.c_str(),
              Dart_GetError(invoked));
      continue;
    }
    if (Dart_IsString(invoked)) {
      const char* s = nullptr;
      if (!Dart_IsError(Dart_StringToCString(invoked, &s)) && s != nullptr) {
        FitzLog("[Fitzing] linker invoke-proof %s => \"%s\"\n",
                b.aot_fn.c_str(), s);
      }
    } else {
      FitzLog("[Fitzing] linker invoke-proof %s: non-String\n",
              b.aot_fn.c_str());
    }
  }

  // Prove by invoking the first binding's AOT function.
  const LinkBinding& first = bindings.front();
  Dart_Handle aot_lib = LookupLibrary(first.aot_lib_uri.c_str());
  if (Dart_IsNull(aot_lib)) {
    aot_lib = Dart_RootLibrary();
  }
  Dart_Handle result = Dart_Invoke(
      aot_lib, Dart_NewStringFromCString(first.aot_fn.c_str()), 0, nullptr);
  if (Dart_IsError(result)) {
    return result;
  }
  if (!Dart_IsString(result)) {
    return Dart_NewApiError("linker: invoke did not return String");
  }
  return result;
}
#endif  // FITZING_ENABLE_LINKER_ATTACH

std::string SiblingPath(const char* dbc_path, const char* sibling_name) {
  std::string p(dbc_path ? dbc_path : "");
  const size_t slash = p.find_last_of('/');
  if (slash == std::string::npos) {
    return sibling_name;
  }
  return p.substr(0, slash + 1) + sibling_name;
}

}  // namespace

bool TryLoadStagedDartBytecode(const char* dbc_path,
                               const char* title_out_path,
                               std::string* error_out) {
  if (!dbc_path) {
    Fail(error_out, "dbc_path is null");
    return false;
  }
  std::ifstream in(dbc_path, std::ios::binary);
  if (!in) {
    Fail(error_out, std::string("no staged Dart bytecode at ") + dbc_path);
    return false;
  }
  std::vector<uint8_t> buf((std::istreambuf_iterator<char>(in)),
                           std::istreambuf_iterator<char>());
  if (!IsDbc3(buf)) {
    Fail(error_out,
         "not DBC3 magic (" + std::to_string(buf.size()) + " bytes)");
    return false;
  }

  if (!Dart_CurrentIsolate()) {
    Fail(error_out, "Dart bytecode load needs current isolate");
    return false;
  }

  uint8_t* data = reinterpret_cast<uint8_t*>(std::malloc(buf.size()));
  if (!data) {
    Fail(error_out, "malloc failed for DBC buffer");
    return false;
  }
  std::memcpy(data, buf.data(), buf.size());

  Dart_Handle td = Dart_NewExternalTypedDataWithFinalizer(
      Dart_TypedData_kUint8, data, static_cast<intptr_t>(buf.size()), data,
      static_cast<intptr_t>(buf.size()), FreePeer);
  if (Dart_IsError(td)) {
    std::free(data);
    Fail(error_out, "external typed data: " + HandleError(td));
    return false;
  }

  if (!Dart_IsBytecode(data, static_cast<intptr_t>(buf.size()))) {
    Fail(error_out, "Dart_IsBytecode returned false");
    return false;
  }

  Dart_Handle lib = Dart_LoadLibraryFromBytecode(td);
  if (Dart_IsError(lib)) {
    Fail(error_out, "Dart_LoadLibraryFromBytecode: " + HandleError(lib));
    return false;
  }
  if (Dart_IsNull(lib)) {
    lib = LookupSpikeDbcLibrary();
    if (Dart_IsNull(lib)) {
      Fail(error_out,
           "LoadLibraryFromBytecode returned null; library lookup failed");
      return false;
    }
  }

  Dart_Handle fin = Dart_FinalizeLoading(true);
  if (Dart_IsError(fin)) {
    Fail(error_out, "Dart_FinalizeLoading: " + HandleError(fin));
    return false;
  }

  const std::string link_path = SiblingPath(dbc_path, "staged.fitzinglink");

  Dart_Handle result;
#if FITZING_ENABLE_LINKER_ATTACH
  result = TryLinkerAttachAndInvoke(lib, link_path.c_str());
  if (Dart_IsError(result)) {
    FitzLog("[Fitzing] linker attach skipped: %s\n",
                 Dart_GetError(result));
    result = InvokeTitle(lib);
  }
#else
  result = InvokeTitle(lib);
#endif
  if (Dart_IsError(result)) {
    Fail(error_out, "invoke title: " + HandleError(result));
    return false;
  }
  if (!Dart_IsString(result)) {
    Fail(error_out, "entry did not return String");
    return false;
  }
  const char* cstr = nullptr;
  if (Dart_IsError(Dart_StringToCString(result, &cstr)) || !cstr) {
    Fail(error_out, "StringToCString failed");
    return false;
  }

  if (!WriteFile(title_out_path, std::string(cstr))) {
    Fail(error_out, std::string("could not write title to ") +
                        (title_out_path ? title_out_path : "(null)"));
    return false;
  }
  FitzLog("[Fitzing] DBC applied title=\"%s\" → %s\n", cstr,
               title_out_path);
  return true;
}

}  // namespace fitzing
