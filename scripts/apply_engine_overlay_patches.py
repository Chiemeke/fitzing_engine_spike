#!/usr/bin/env python3
"""Apply Fitzing patches onto a synced Flutter engine tree (idempotent).

Usage:
  apply_engine_overlay_patches.py <engine_src>
where <engine_src> is …/engine/src/flutter (contains shell/platform/…).
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

EXTERN = """
// Fitzing OTA: cold-start FZBC apply (defined in fitzing_ios_hook.mm).
extern "C" void FitzingTryApplyStagedPatchOnIOS();
"""

CREATE_SHELL_HOOK = """
  // Implicit engines (FlutterViewController) call createShell, not
  // runWithEntrypoint — apply staged Fitzing patch before the shell/Dart runs.
  FitzingTryApplyStagedPatchOnIOS();
"""

DART_PROJECT_EXTERN = """
// Fitzing OTA: load staged DBC3 after root isolate is current.
extern "C" void FitzingOnRootIsolateCreated();
"""

DART_PROJECT_CALLBACK = """
  // Fitzing: interpret staged.fitzingdbc once the root isolate is current.
  settings.root_isolate_create_callback =
      [](const flutter::DartIsolate&) { FitzingOnRootIsolateCreated(); };
"""

ANDROID_MAIN_EXTERN = """
// Fitzing OTA: storage root + cold-start FZBC + DBC3 isolate callback.
extern "C" void FitzingAndroidSetStorageRoot(const char* path);
extern "C" void FitzingTryApplyStagedPatchOnAndroid();
extern "C" void FitzingOnRootIsolateCreated();
"""

ANDROID_STORAGE_HOOK = """
  // Fitzing: path_provider Application Support ≈ filesDir (appStoragePath).
  {
    const std::string fitzing_storage =
        fml::jni::JavaStringToString(env, appStoragePath);
    FitzingAndroidSetStorageRoot(fitzing_storage.c_str());
  }
"""

ANDROID_ISOLATE_CALLBACK = """
  // Fitzing: interpret staged.fitzingdbc once the root isolate is current.
  settings.root_isolate_create_callback =
      [](const flutter::DartIsolate&) { FitzingOnRootIsolateCreated(); };
"""

ANDROID_SHELL_EXTERN = """
// Fitzing OTA: apply staged FZBC before Shell::Create.
extern "C" void FitzingTryApplyStagedPatchOnAndroid();
"""

ANDROID_SHELL_HOOK = """
  // Fitzing: apply staged.fitzingpatch before the shell/Dart runs.
  FitzingTryApplyStagedPatchOnAndroid();
"""


def patch_platform_build_gn(path: Path) -> str:
    text = path.read_text()
    if '"fitzing"' in text:
        return "platform BUILD.gn: already has fitzing"
    text2, n1 = re.subn(
        r"(if \(is_mac \|\| is_ios\) \{\n\s*deps = \[\n\s*)\"darwin\",",
        r'\1"darwin",\n      "fitzing",',
        text,
        count=1,
    )
    text3, n2 = re.subn(
        r"(else if \(is_android\) \{\n\s*deps = \[\n\s*)\"android\",",
        r'\1"android",\n      "fitzing",',
        text2,
        count=1,
    )
    if n1 + n2 == 0:
        text3, n1 = re.subn(
            r'(if \(is_mac \|\| is_ios\) \{\n\s*deps = \[ )"darwin"( \])',
            r'\1"darwin", "fitzing"\2',
            text,
            count=1,
        )
        text3, n2 = re.subn(
            r'(else if \(is_android\) \{\n\s*deps = \[ )"android"( \])',
            r'\1"android", "fitzing"\2',
            text3,
            count=1,
        )
    if n1 + n2 == 0:
        raise SystemExit(f"failed to patch fitzing into {path}")
    path.write_text(text3)
    return f"platform BUILD.gn: added fitzing (ios/mac={n1} android={n2})"


def patch_ios_framework_dylib(path: Path) -> str:
    text = path.read_text()
    if "//flutter/shell/platform/fitzing" in text:
        return "ios BUILD.gn: dylib already depends on fitzing"
    text2, n = re.subn(
        r'(shared_library\("create_flutter_framework_dylib"\) \{.*?deps = \[\n\s*)(":flutter_framework_source",)',
        r'\1\2\n    "//flutter/shell/platform/fitzing",',
        text,
        count=1,
        flags=re.S,
    )
    if n == 0:
        # Upstream (fresh checkout) writes the single dep on one line.
        text2, n = re.subn(
            r'(shared_library\("create_flutter_framework_dylib"\) \{.*?)deps = \[ ":flutter_framework_source" \]',
            r'\1deps = [\n    ":flutter_framework_source",\n    "//flutter/shell/platform/fitzing",\n  ]',
            text,
            count=1,
            flags=re.S,
        )
    if n == 0:
        raise SystemExit(f"failed to add fitzing dep in {path}")
    path.write_text(text2)
    return "ios BUILD.gn: linked fitzing into create_flutter_framework_dylib"


def patch_android_shell_native(path: Path) -> str:
    """Link fitzing into libflutter.so (platform group alone does not)."""
    text = path.read_text()
    if "//flutter/shell/platform/fitzing" in text:
        return "android BUILD.gn: flutter_shell_native already depends on fitzing"
    text2, n = re.subn(
        r'(shared_library\("flutter_shell_native"\) \{\n'
        r'  inputs = \[ "android_exports\.lst" \]\n'
        r'  output_name = "flutter"\n'
        r'  deps = \[ ":flutter_shell_native_src" \]\n)',
        r'\1  deps += [ "//flutter/shell/platform/fitzing" ]\n',
        text,
        count=1,
    )
    if n == 0:
        text2, n = re.subn(
            r'(shared_library\("flutter_shell_native"\) \{.*?deps = \[ ":flutter_shell_native_src" \]\n)',
            r'\1  deps += [ "//flutter/shell/platform/fitzing" ]\n',
            text,
            count=1,
            flags=re.S,
        )
    if n == 0:
        raise SystemExit(f"failed to add fitzing dep in {path}")
    path.write_text(text2)
    return "android BUILD.gn: linked fitzing into flutter_shell_native"


def patch_flutter_main_cc(path: Path) -> str:
    text = path.read_text()
    notes: list[str] = []

    if 'extern "C" void FitzingAndroidSetStorageRoot' not in text:
        anchor = "namespace flutter {"
        if anchor not in text:
            raise SystemExit(f"no flutter namespace anchor in {path}")
        text = text.replace(
            anchor, ANDROID_MAIN_EXTERN.lstrip("\n") + "\n" + anchor, 1
        )
        notes.append("added externs")

    # Call site (not the extern decl which also contains the symbol name).
    if "FitzingAndroidSetStorageRoot(fitzing_storage.c_str())" not in text:
        anchor = (
            "  flutter::DartCallbackCache::SetCachePath(\n"
            "      fml::jni::JavaStringToString(env, appStoragePath));"
        )
        if anchor not in text:
            raise SystemExit(f"SetCachePath(appStoragePath) anchor missing in {path}")
        text = text.replace(anchor, anchor + "\n" + ANDROID_STORAGE_HOOK, 1)
        notes.append("wired storage root")
    else:
        notes.append("storage root present")

    if "settings.root_isolate_create_callback" in text and (
        "FitzingOnRootIsolateCreated()" in text
    ):
        notes.append("root_isolate callback present")
    else:
        anchor = "  settings.enable_platform_isolates = true;"
        if anchor not in text:
            raise SystemExit(f"enable_platform_isolates anchor missing in {path}")
        text = text.replace(anchor, anchor + "\n" + ANDROID_ISOLATE_CALLBACK, 1)
        notes.append("wired root_isolate_create_callback")

    path.write_text(text)
    return "flutter_main.cc: " + ", ".join(notes)


def patch_android_shell_holder_cc(path: Path) -> str:
    text = path.read_text()
    notes: list[str] = []

    if 'extern "C" void FitzingTryApplyStagedPatchOnAndroid' not in text:
        anchor = "namespace flutter {"
        if anchor not in text:
            raise SystemExit(f"no flutter namespace anchor in {path}")
        text = text.replace(
            anchor, ANDROID_SHELL_EXTERN.lstrip("\n") + "\n" + anchor, 1
        )
        notes.append("added extern")

    # Extern also ends with `();` — key off the unique comment from ANDROID_SHELL_HOOK.
    shell_hook_marker = (
        "  // Fitzing: apply staged.fitzingpatch before the shell/Dart runs.\n"
        "  FitzingTryApplyStagedPatchOnAndroid();\n"
    )
    if shell_hook_marker in text:
        notes.append("Shell::Create hook present")
    else:
        # Insert immediately before the primary Shell::Create assignment.
        anchor = (
            "  shell_ =\n"
            "      Shell::Create(GetDefaultPlatformData(),  // window data"
        )
        if anchor not in text:
            raise SystemExit(f"Shell::Create anchor missing in {path}")
        text = text.replace(anchor, ANDROID_SHELL_HOOK + "\n" + anchor, 1)
        notes.append("inserted pre-Shell::Create FZBC hook")

    path.write_text(text)
    return "android_shell_holder.cc: " + ", ".join(notes)


def patch_flutter_engine_mm(path: Path) -> str:
    text = path.read_text()
    notes: list[str] = []

    if "FitzingTryApplyStagedPatchOnIOS" not in text or 'extern "C" void FitzingTryApplyStagedPatchOnIOS' not in text:
        if "FLUTTER_ASSERT_ARC" not in text:
            raise SystemExit(f"no FLUTTER_ASSERT_ARC anchor in {path}")
        text = text.replace("FLUTTER_ASSERT_ARC", EXTERN.lstrip("\n") + "\nFLUTTER_ASSERT_ARC", 1)
        notes.append("added extern")

    # Prefer createShell; strip a duplicate call sitting only in runWithEntrypoint.
    text2, n_rm = re.subn(
        r"\n  // Apply staged Fitzing patch \(if any\) before Dart isolate runs\.\n"
        r"  FitzingTryApplyStagedPatchOnIOS\(\);\n\n"
        r"  if \(\[self createShell:",
        "\n  if ([self createShell:",
        text,
        count=1,
    )
    if n_rm:
        text = text2
        notes.append("removed runWithEntrypoint duplicate")

    create_shell = re.search(
        r"- \(BOOL\)createShell:\(NSString\*\)entrypoint\n"
        r"\s+libraryURI:\(NSString\*\)libraryURI\n"
        r"\s+initialRoute:\(NSString\*\)initialRoute \{\n"
        # 3.50+ adds main-thread/destroyed checks before the _shell guard.
        r".*?"
        r"  if \(_shell != nullptr\) \{\n"
        r"    \[FlutterLogger logWarning:@\"This FlutterEngine was already invoked\.\"\];\n"
        r"    return NO;\n"
        r"  \}\n",
        text,
        flags=re.S,
    )
    if not create_shell:
        raise SystemExit(f"createShell pattern not found in {path}")

    after_guard = create_shell.end()
    window = text[after_guard : after_guard + 280]
    if "FitzingTryApplyStagedPatchOnIOS();" in window:
        notes.append("createShell hook present")
    else:
        text = text[:after_guard] + CREATE_SHELL_HOOK + text[after_guard:]
        notes.append("inserted createShell hook")

    path.write_text(text)
    return "FlutterEngine.mm: " + ", ".join(notes)


DART_API_DECL = """
/**
 * Fitzing linker: attach bytecode from [source_function] onto
 * [target_function] so later invokes interpret DBC (no JIT).
 * Both handles must be Function objects; source must HaveBytecode.
 */
DART_EXPORT DART_API_WARN_UNUSED_RESULT Dart_Handle
Dart_FunctionAttachBytecodeFrom(Dart_Handle target_function,
                                Dart_Handle source_function);

/**
 * Look up a top-level [function_name] in [library] (Function handle, or null).
 * Prefer this over Dart_GetField — top-level functions are not fields.
 */
DART_EXPORT DART_API_WARN_UNUSED_RESULT Dart_Handle
Dart_LibraryLookupFunction(Dart_Handle library, Dart_Handle function_name);

/**
 * Fitzing linker: look up an instance/static method [function_name] on
 * [class_name] inside [library]. Returns a Function handle, or null if
 * not found. Private class/method names (leading '_') are allowed.
 */
DART_EXPORT DART_API_WARN_UNUSED_RESULT Dart_Handle
Dart_ClassLookupFunction(Dart_Handle library,
                         Dart_Handle class_name,
                         Dart_Handle function_name);
"""

DART_API_IMPL = r'''
DART_EXPORT Dart_Handle
Dart_FunctionAttachBytecodeFrom(Dart_Handle target_function,
                                Dart_Handle source_function) {
#if defined(DART_DYNAMIC_MODULES)
  DARTSCOPE(Thread::Current());
  const Function& target = Api::UnwrapFunctionHandle(Z, target_function);
  if (target.IsNull()) {
    RETURN_TYPE_ERROR(Z, target_function, Function);
  }
  const Function& source = Api::UnwrapFunctionHandle(Z, source_function);
  if (source.IsNull()) {
    RETURN_TYPE_ERROR(Z, source_function, Function);
  }
  if (!source.HasBytecode()) {
    return Api::NewError(
        "%s: source function has no bytecode to attach.", CURRENT_FUNC);
  }
  if (target.HasBytecode()) {
    return Api::NewError(
        "%s: target function already has bytecode attached.", CURRENT_FUNC);
  }
  const Bytecode& bytecode = Bytecode::Handle(Z, source.GetBytecode());
  SafepointWriteRwLocker ml(T, T->isolate_group()->program_lock());
  // AOT targets start with a null bytecode slot; AttachBytecode redirects
  // entry_point → InterpretCall. Sharing the Bytecode object is OK for the
  // week-1 spike (source remains loaded but host invokes the target).
  target.AttachBytecode(bytecode);
  return Api::Success();
#else
  return Api::NewError(
      "%s: Cannot attach bytecode; dynamic modules are disabled.",
      CURRENT_FUNC);
#endif  // defined(DART_DYNAMIC_MODULES)
}

DART_EXPORT Dart_Handle
Dart_LibraryLookupFunction(Dart_Handle library, Dart_Handle function_name) {
  DARTSCOPE(Thread::Current());
  const Library& lib = Api::UnwrapLibraryHandle(Z, library);
  if (lib.IsNull()) {
    RETURN_TYPE_ERROR(Z, library, Library);
  }
  const String& name = Api::UnwrapStringHandle(Z, function_name);
  if (name.IsNull()) {
    RETURN_TYPE_ERROR(Z, function_name, String);
  }
  const Function& func =
      Function::Handle(Z, lib.LookupFunctionAllowPrivate(name));
  if (func.IsNull()) {
    return Api::Null();
  }
  return Api::NewHandle(T, func.ptr());
}

DART_EXPORT Dart_Handle
Dart_ClassLookupFunction(Dart_Handle library,
                         Dart_Handle class_name,
                         Dart_Handle function_name) {
  DARTSCOPE(Thread::Current());
  const Library& lib = Api::UnwrapLibraryHandle(Z, library);
  if (lib.IsNull()) {
    RETURN_TYPE_ERROR(Z, library, Library);
  }
  const String& cls_name = Api::UnwrapStringHandle(Z, class_name);
  if (cls_name.IsNull()) {
    RETURN_TYPE_ERROR(Z, class_name, String);
  }
  const String& name = Api::UnwrapStringHandle(Z, function_name);
  if (name.IsNull()) {
    RETURN_TYPE_ERROR(Z, function_name, String);
  }
  const Class& cls = Class::Handle(Z, lib.LookupClassAllowPrivate(cls_name));
  if (cls.IsNull()) {
    return Api::Null();
  }
  cls.EnsureDeclarationLoaded();
  // Prefer instance methods (State.build / StatelessWidget.build); then any.
  Function& func =
      Function::Handle(Z, cls.LookupDynamicFunctionUnsafe(name));
  if (func.IsNull()) {
    func = cls.LookupFunctionAllowPrivate(name);
  }
  if (func.IsNull()) {
    return Api::Null();
  }
  return Api::NewHandle(T, func.ptr());
}
'''


def patch_dart_api_h(path: Path) -> str:
    text = path.read_text()
    notes: list[str] = []
    if "Dart_FunctionAttachBytecodeFrom" not in text:
        anchor = "Dart_LoadLibraryFromBytecode(Dart_Handle bytecode_buffer);"
        if anchor not in text:
            raise SystemExit(f"LoadLibraryFromBytecode decl missing in {path}")
        text = text.replace(anchor, anchor + "\n" + DART_API_DECL, 1)
        notes.append("added AttachBytecode + LibraryLookupFunction")
    elif "Dart_LibraryLookupFunction" not in text:
        anchor = """Dart_FunctionAttachBytecodeFrom(Dart_Handle target_function,
                                Dart_Handle source_function);"""
        if anchor not in text:
            raise SystemExit(f"AttachBytecode decl missing in {path}")
        extra = """
/**
 * Look up a top-level [function_name] in [library] (Function handle, or null).
 * Prefer this over Dart_GetField — top-level functions are not fields.
 */
DART_EXPORT DART_API_WARN_UNUSED_RESULT Dart_Handle
Dart_LibraryLookupFunction(Dart_Handle library, Dart_Handle function_name);

/**
 * Fitzing linker: look up an instance/static method [function_name] on
 * [class_name] inside [library]. Returns a Function handle, or null if
 * not found. Private class/method names (leading '_') are allowed.
 */
DART_EXPORT DART_API_WARN_UNUSED_RESULT Dart_Handle
Dart_ClassLookupFunction(Dart_Handle library,
                         Dart_Handle class_name,
                         Dart_Handle function_name);
"""
        text = text.replace(anchor, anchor + "\n" + extra, 1)
        notes.append("added LibraryLookupFunction + ClassLookupFunction")
    elif "Dart_ClassLookupFunction" not in text:
        anchor = """Dart_LibraryLookupFunction(Dart_Handle library, Dart_Handle function_name);"""
        if anchor not in text:
            raise SystemExit(f"LibraryLookupFunction decl missing in {path}")
        extra = """
/**
 * Fitzing linker: look up an instance/static method [function_name] on
 * [class_name] inside [library]. Returns a Function handle, or null if
 * not found. Private class/method names (leading '_') are allowed.
 */
DART_EXPORT DART_API_WARN_UNUSED_RESULT Dart_Handle
Dart_ClassLookupFunction(Dart_Handle library,
                         Dart_Handle class_name,
                         Dart_Handle function_name);
"""
        text = text.replace(anchor, anchor + "\n" + extra, 1)
        notes.append("added ClassLookupFunction")
    else:
        notes.append("linker APIs present")
    path.write_text(text)
    return "dart_api.h: " + ", ".join(notes)


def patch_dart_api_impl(path: Path) -> str:
    text = path.read_text()
    notes: list[str] = []
    if "Dart_FunctionAttachBytecodeFrom" not in text:
        idx = text.find("Dart_LoadLibraryFromBytecode")
        if idx < 0:
            raise SystemExit(f"LoadLibraryFromBytecode missing in {path}")
        sub = text[idx:]
        end = sub.find("#endif  // defined(DART_DYNAMIC_MODULES)\n}\n")
        if end < 0:
            raise SystemExit(f"could not find end of LoadLibraryFromBytecode in {path}")
        end = idx + end + len("#endif  // defined(DART_DYNAMIC_MODULES)\n}\n")
        text = text[:end] + "\n" + DART_API_IMPL + text[end:]
        notes.append("added AttachBytecode + LibraryLookupFunction")
    elif "Dart_LibraryLookupFunction" not in text:
        # Insert after existing AttachBytecode function.
        marker = "Dart_FunctionAttachBytecodeFrom"
        idx = text.find(marker)
        if idx < 0:
            raise SystemExit(f"AttachBytecode missing in {path}")
        # Find end of AttachBytecode: its #endif / }\n after the marker.
        sub = text[idx:]
        end = sub.find("#endif  // defined(DART_DYNAMIC_MODULES)\n}\n")
        if end < 0:
            raise SystemExit(f"could not find end of AttachBytecode in {path}")
        end = idx + end + len("#endif  // defined(DART_DYNAMIC_MODULES)\n}\n")
        lookup_impl = r'''
DART_EXPORT Dart_Handle
Dart_LibraryLookupFunction(Dart_Handle library, Dart_Handle function_name) {
  DARTSCOPE(Thread::Current());
  const Library& lib = Api::UnwrapLibraryHandle(Z, library);
  if (lib.IsNull()) {
    RETURN_TYPE_ERROR(Z, library, Library);
  }
  const String& name = Api::UnwrapStringHandle(Z, function_name);
  if (name.IsNull()) {
    RETURN_TYPE_ERROR(Z, function_name, String);
  }
  const Function& func =
      Function::Handle(Z, lib.LookupFunctionAllowPrivate(name));
  if (func.IsNull()) {
    return Api::Null();
  }
  return Api::NewHandle(T, func.ptr());
}

DART_EXPORT Dart_Handle
Dart_ClassLookupFunction(Dart_Handle library,
                         Dart_Handle class_name,
                         Dart_Handle function_name) {
  DARTSCOPE(Thread::Current());
  const Library& lib = Api::UnwrapLibraryHandle(Z, library);
  if (lib.IsNull()) {
    RETURN_TYPE_ERROR(Z, library, Library);
  }
  const String& cls_name = Api::UnwrapStringHandle(Z, class_name);
  if (cls_name.IsNull()) {
    RETURN_TYPE_ERROR(Z, class_name, String);
  }
  const String& name = Api::UnwrapStringHandle(Z, function_name);
  if (name.IsNull()) {
    RETURN_TYPE_ERROR(Z, function_name, String);
  }
  const Class& cls = Class::Handle(Z, lib.LookupClassAllowPrivate(cls_name));
  if (cls.IsNull()) {
    return Api::Null();
  }
  cls.EnsureDeclarationLoaded();
  Function& func =
      Function::Handle(Z, cls.LookupDynamicFunctionUnsafe(name));
  if (func.IsNull()) {
    func = cls.LookupFunctionAllowPrivate(name);
  }
  if (func.IsNull()) {
    return Api::Null();
  }
  return Api::NewHandle(T, func.ptr());
}
'''
        text = text[:end] + "\n" + lookup_impl + text[end:]
        notes.append("added LibraryLookupFunction + ClassLookupFunction")
    elif "Dart_ClassLookupFunction" not in text:
        marker = "Dart_LibraryLookupFunction"
        idx = text.find(marker)
        if idx < 0:
            raise SystemExit(f"LibraryLookupFunction missing in {path}")
        sub = text[idx:]
        # End of LibraryLookupFunction body.
        end = sub.find("return Api::NewHandle(T, func.ptr());\n}\n")
        if end < 0:
            raise SystemExit(f"could not find end of LibraryLookupFunction in {path}")
        end = idx + end + len("return Api::NewHandle(T, func.ptr());\n}\n")
        class_lookup_impl = r'''
DART_EXPORT Dart_Handle
Dart_ClassLookupFunction(Dart_Handle library,
                         Dart_Handle class_name,
                         Dart_Handle function_name) {
  DARTSCOPE(Thread::Current());
  const Library& lib = Api::UnwrapLibraryHandle(Z, library);
  if (lib.IsNull()) {
    RETURN_TYPE_ERROR(Z, library, Library);
  }
  const String& cls_name = Api::UnwrapStringHandle(Z, class_name);
  if (cls_name.IsNull()) {
    RETURN_TYPE_ERROR(Z, class_name, String);
  }
  const String& name = Api::UnwrapStringHandle(Z, function_name);
  if (name.IsNull()) {
    RETURN_TYPE_ERROR(Z, function_name, String);
  }
  const Class& cls = Class::Handle(Z, lib.LookupClassAllowPrivate(cls_name));
  if (cls.IsNull()) {
    return Api::Null();
  }
  cls.EnsureDeclarationLoaded();
  Function& func =
      Function::Handle(Z, cls.LookupDynamicFunctionUnsafe(name));
  if (func.IsNull()) {
    func = cls.LookupFunctionAllowPrivate(name);
  }
  if (func.IsNull()) {
    return Api::Null();
  }
  return Api::NewHandle(T, func.ptr());
}
'''
        text = text[:end] + "\n" + class_lookup_impl + text[end:]
        notes.append("added ClassLookupFunction")
    else:
        notes.append("linker APIs present")
    path.write_text(text)
    return "dart_api_impl.cc: " + ", ".join(notes)


def patch_directory_macos_readdir(path: Path) -> str:
    """MacOSX 26 deprecates readdir_r; -Werror stops android_release host tools."""
    text = path.read_text()
    marker = "Fitzing: MacOSX 26 deprecates readdir_r"
    if marker in text:
        return "directory_macos.cc: readdir_r warning already suppressed"
    anchor = '#include "platform/signal_blocker.h"\n'
    if anchor not in text:
        raise SystemExit(f"signal_blocker anchor missing in {path}")
    insert = (
        anchor
        + f"\n// {marker}; -Werror fails android_release host tools.\n"
        + '#pragma clang diagnostic ignored "-Wdeprecated-declarations"\n'
    )
    path.write_text(text.replace(anchor, insert, 1))
    return "directory_macos.cc: suppressed readdir_r deprecation"


def patch_flutter_dart_project_mm(path: Path) -> str:
    text = path.read_text()
    notes: list[str] = []

    if 'extern "C" void FitzingOnRootIsolateCreated' not in text:
        if "FLUTTER_ASSERT_ARC" not in text:
            raise SystemExit(f"no FLUTTER_ASSERT_ARC in {path}")
        text = text.replace(
            "FLUTTER_ASSERT_ARC",
            "FLUTTER_ASSERT_ARC\n" + DART_PROJECT_EXTERN,
            1,
        )
        notes.append("added extern")

    if "FitzingOnRootIsolateCreated(); }" in text.replace("\n", " "):
        notes.append("root_isolate callback present")
    else:
        anchor = "settings.enable_platform_isolates = true;"
        if anchor not in text:
            raise SystemExit(f"enable_platform_isolates anchor missing in {path}")
        text = text.replace(anchor, anchor + "\n" + DART_PROJECT_CALLBACK, 1)
        notes.append("wired root_isolate_create_callback")

    path.write_text(text)
    return "FlutterDartProject.mm: " + ", ".join(notes)


def main() -> None:
    args = [a for a in sys.argv[1:] if a]
    dry_run = False
    if "--dry-run" in args:
        dry_run = True
        args.remove("--dry-run")
    if len(args) != 1:
        raise SystemExit(__doc__ + "\nOptional: --dry-run (validate anchors, no writes)")
    engine_src = Path(args[0]).resolve()
    if not (engine_src / "shell" / "platform").is_dir():
        raise SystemExit(f"not an engine src flutter tree: {engine_src}")

    targets = [
        (
            "platform BUILD.gn",
            engine_src / "shell" / "platform" / "BUILD.gn",
            patch_platform_build_gn,
        ),
        (
            "ios BUILD.gn",
            engine_src / "shell" / "platform" / "darwin" / "ios" / "BUILD.gn",
            patch_ios_framework_dylib,
        ),
        (
            "android BUILD.gn",
            engine_src / "shell" / "platform" / "android" / "BUILD.gn",
            patch_android_shell_native,
        ),
        (
            "FlutterEngine.mm",
            engine_src
            / "shell"
            / "platform"
            / "darwin"
            / "ios"
            / "framework"
            / "Source"
            / "FlutterEngine.mm",
            patch_flutter_engine_mm,
        ),
        (
            "FlutterDartProject.mm",
            engine_src
            / "shell"
            / "platform"
            / "darwin"
            / "ios"
            / "framework"
            / "Source"
            / "FlutterDartProject.mm",
            patch_flutter_dart_project_mm,
        ),
        (
            "flutter_main.cc",
            engine_src / "shell" / "platform" / "android" / "flutter_main.cc",
            patch_flutter_main_cc,
        ),
        (
            "android_shell_holder.cc",
            engine_src / "shell" / "platform" / "android" / "android_shell_holder.cc",
            patch_android_shell_holder_cc,
        ),
        (
            "directory_macos.cc",
            engine_src
            / "third_party"
            / "dart"
            / "runtime"
            / "bin"
            / "directory_macos.cc",
            patch_directory_macos_readdir,
        ),
        (
            "dart_api.h",
            engine_src / "third_party" / "dart" / "runtime" / "include" / "dart_api.h",
            patch_dart_api_h,
        ),
        (
            "dart_api_impl.cc",
            engine_src / "third_party" / "dart" / "runtime" / "vm" / "dart_api_impl.cc",
            patch_dart_api_impl,
        ),
    ]

    if dry_run:
        # Apply against temp copies so anchors are validated without touching the tree.
        import shutil
        import tempfile

        results: list[str] = []
        with tempfile.TemporaryDirectory(prefix="fitzing_patch_dry_") as tmp:
            for label, path, fn in targets:
                if not path.is_file():
                    raise SystemExit(f"dry-run missing {path}")
                dest = Path(tmp) / path.name
                # Preserve unique names when multiple BUILD.gn appear.
                dest = Path(tmp) / f"{label.replace(' ', '_').replace('/', '_')}"
                shutil.copy2(path, dest)
                try:
                    msg = fn(dest)
                    results.append(f"[dry] {msg}")
                except SystemExit as e:
                    raise SystemExit(f"dry-run FAILED on {label}: {e}") from e
        for line in results:
            print(f"  {line}")
        print("  dry-run OK (no engine files modified)")
        return

    results = [fn(path) for _, path, fn in targets]
    for line in results:
        print(f"  {line}")


if __name__ == "__main__":
    main()
