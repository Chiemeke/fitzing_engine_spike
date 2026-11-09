#!/usr/bin/env bash
# Compiles the real app into a bytecode module, builds the compiled host for iOS
# on the custom engine, and boots it on a device.
# Usage: boot_real_app_ios.sh <app-worktree> <work-dir> <device-id>
set -uo pipefail
W="$1"; S="$2"; DEVICE="$3"
X="$(cd "$(dirname "$0")" && pwd)"
EN="$HOME/Documents/fitzing_flutter_engine/src/flutter/engine/src"
OUT="$EN/out/host_release_arm64"
PLAT="$OUT/flutter_patched_sdk/platform_strong.dill"
D="$HOME/Documents/flutter/bin/cache/dart-sdk/bin/dart"
DBC="$EN/flutter/third_party/dart/pkg/dart2bytecode"
SDK_PACKAGES="$EN/flutter/third_party/dart/.dart_tool/package_config.json"
PK="$W/.dart_tool/package_config.json"
BUNDLE=com.example.fitzing
MODULE="$W/assets/ota/whole_app.fitzingdbc"
mkdir -p "$S"; cd "$W"

gk() {
  "$OUT/dart-sdk/bin/dartaotruntime" "$OUT/dart-sdk/bin/snapshots/gen_kernel_aot.dart.snapshot" \
    --platform "$PLAT" --packages "$PK" --target flutter --no-aot --no-embed-sources \
    -Ddart.vm.profile=false -Ddart.vm.product=true "$@"
}
dbc() {
  (cd "$DBC" && "$D" run --verbosity=error bin/dart2bytecode.dart --platform "$PLAT" --target flutter \
    --packages "$S/module_packages.json" --import-dill "$S/deps.dill" \
    -Ddart.vm.profile=false -Ddart.vm.product=true "$@")
}

echo "=== pub get"; flutter pub get 2>&1 | tail -1

echo "=== host: Flutter, packages and the bridge"
BARREL="$S/deps_barrel.dart"
{
  grep -rhoE "^(import|export) 'package:[^']+'" lib --include='*.dart' \
    | grep -oE "package:[^']+" | grep -v '^package:fitzing/' | sort -u \
    | awk '{ printf "import \x27%s\x27 as p%d;\n", $0, NR }'
  echo "import 'package:fitzing/core/ota/whole_app_bridge.dart' as bridge;"
  echo 'void main() { bridge.runPatchedMainIfRegistered(); }'
} > "$BARREL"
gk --output "$S/deps-plain.dill" "$BARREL" > "$S/plain.log" 2>&1 || { head -20 "$S/plain.log"; exit 1; }
"$D" run --verbosity=error --packages="$SDK_PACKAGES" "$X/list_libs.dart" "$S/deps-plain.dill" \
  | grep -v 'deps_barrel' > "$S/libs.txt"
libs() {
  for d in core async collection convert math typed_data ui io isolate developer ffi; do
    echo "  - library: 'dart:$d'"
  done
  sed "s/.*/  - library: '&'/" "$S/libs.txt"
}
{ echo 'callable:'; libs; echo 'extendable:'; libs; echo 'can-be-overridden:'; libs; } > "$S/interface.yaml"
gk --dynamic-interface "$S/interface.yaml" --output "$S/deps.dill" "$BARREL" > "$S/host.log" 2>&1 || { head -20 "$S/host.log"; exit 1; }
echo "libraries exposed: $(wc -l < "$S/libs.txt")"

echo "=== module: renamed copy of lib/"
rm -rf "$S/ota_src"; mkdir -p "$S/ota_src"; cp -R lib "$S/ota_src/lib"
find "$S/ota_src/lib" -type f -name '*.dart' -print0 \
  | xargs -0 sed -i '' -E "s#(['\"])package:fitzing/#\1package:fitzing_ota/#g"
cat > "$S/ota_src/lib/ota_entry.dart" <<'DART'
import 'package:fitzing/core/ota/whole_app_bridge.dart' as host;
import 'package:fitzing_ota/core/ota/whole_app_bridge.dart' as copy;
import 'package:fitzing_ota/main.dart' as app;

void _start() {
  copy.runningFromBytecode = true;
  app.main();
}

@pragma('vm:entry-point')
String patchedTitle() {
  try {
    host.fitzingRegisterPatchedMain(_start);
    return 'whole app registered';
  } catch (error, stack) {
    return 'register failed: $error\n$stack';
  }
}

@pragma('dyn-module:entry-point')
String main() => patchedTitle();
DART
python3 -I - "$PK" "$S/module_packages.json" "$S/ota_src" <<'PY'
import json, os, sys
src, out, root = sys.argv[1:4]
c = json.load(open(src))
for p in c["packages"]:
    if not p["rootUri"].startswith("file:"):
        p["rootUri"] = "file://" + os.path.normpath(os.path.join(os.path.dirname(src), p["rootUri"]))
    if p["name"] == "fitzing":
        version = p.get("languageVersion", "3.0")
c["packages"].append({"name": "fitzing_ota", "rootUri": "file://" + root, "packageUri": "lib/", "languageVersion": version})
json.dump(c, open(out, "w"))
PY
ENTRY=package:fitzing_ota/ota_entry.dart
dbc --validate "$S/interface.yaml" --output "$S/validated.dbc" "$ENTRY" > "$S/validate.log" 2>&1
OTHER=$(grep ' Error: ' "$S/validate.log" | grep -vc 'Dynamic calls are not allowed')
echo "dynamic-call notes: $(grep -c 'Dynamic calls are not allowed' "$S/validate.log")  other errors: $OTHER"
if [[ "$OTHER" != 0 ]]; then grep ' Error: ' "$S/validate.log" | grep -v 'Dynamic calls' | head -15 | cut -c1-220; exit 1; fi
dbc --output "$MODULE" "$ENTRY" > "$S/module.log" 2>&1 || { tail -20 "$S/module.log" | cut -c1-220; exit 1; }
ls -l "$MODULE" | awk '{print $5" bytes"}'

echo "=== iOS release host on custom engine"
flutter build ios --release \
  --local-engine=ios_release --local-engine-host=host_release_arm64 \
  --local-engine-src-path="$EN" \
  --extra-front-end-options="--dynamic-interface=$S/interface.yaml" \
  --dart-define=FITZING_ENGINE_REVISION=425cfb54d01a9472b3e81d9e76fd63a4a44cfbcb > "$S/build.log" 2>&1
echo "build rc=$?"; tail -12 "$S/build.log" | cut -c1-200
APP="$W/build/ios/iphoneos/Runner.app"
[[ -d "$APP" ]] || exit 1
echo "App binary: $(ls -l "$APP/Frameworks/App.framework/App" | awk '{print $5}') bytes"

launch() {
  perl -e 'alarm shift; exec @ARGV' "$1" xcrun devicectl device process launch --console --terminate-existing \
    --device "$DEVICE" "$BUNDLE" > "$S/$2.log" 2>&1
  grep -E 'WholeApp|\[Fitzing\] (loading|Dart bytecode)|Unhandled|Exception|FATAL|Failed to' "$S/$2.log" \
    | grep -v 'provisioning paramter' | sed -E 's#/var/mobile/[^ ]*/##' | cut -c1-230 | head -30
}
echo "=== install"; xcrun devicectl device install app --device "$DEVICE" "$APP" 2>&1 | tail -1 | cut -c1-120
for n in 1 2 3; do echo "=== launch $n"; launch 30 "launch$n"; done
echo DONE
