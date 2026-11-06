// Load staged Dart bytecode (DBC3) into the current isolate via the
// DART_DYNAMIC_MODULES interpreter — no JIT / no executable pages.
#ifndef FLUTTER_SHELL_PLATFORM_FITZING_DART_MODULE_H_
#define FLUTTER_SHELL_PLATFORM_FITZING_DART_MODULE_H_

#include <string>

namespace fitzing {

// Reads `dbc_path` (DBC3), Dart_LoadLibraryFromBytecode + invoke
// `patchedTitle()`, writes the returned string to `title_out_path`.
// On failure, sets *error_out (if non-null) and returns false.
bool TryLoadStagedDartBytecode(const char* dbc_path,
                               const char* title_out_path,
                               std::string* error_out);

}  // namespace fitzing

#endif  // FLUTTER_SHELL_PLATFORM_FITZING_DART_MODULE_H_
