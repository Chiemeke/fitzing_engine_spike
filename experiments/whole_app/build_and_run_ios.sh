#!/usr/bin/env bash
# Builds the compiled host and bytecode module, then boots the module on an iPhone.
# Usage: build_and_run_ios.sh <work-dir> <device-id>
set -uo pipefail
S="$1"; DEVICE="$2"
E="$(cd "$(dirname "$0")/../.." && pwd)"
X="$E/experiments/whole_app"
EN="$HOME/Documents/fitzing_flutter_engine/src/flutter/engine/src"
OUT="$EN/out/host_release_arm64"
PLAT="$OUT/flutter_patched_sdk/platform_strong.dill"
PK="$E/.dart_tool/package_config.json"
D="$HOME/Documents/flutter/bin/cache/dart-sdk/bin/dart"
DBC="$EN/flutter/third_party/dart/pkg/dart2bytecode"
HOST="$E/lib/whole_app_main.dart"
BUNDLE=com.fitzing.fitzingEngineSpike
mkdir -p "$S"; cd "$E"

gk() {
  "$OUT/dart-sdk/bin/dartaotruntime" "$OUT/dart-sdk/bin/snapshots/gen_kernel_aot.dart.snapshot" \
    --platform "$PLAT" --packages "$PK" --target flutter --no-aot --no-embed-sources \
    -Ddart.vm.profile=false -Ddart.vm.product=true "$@"
}

flutter pub get >/dev/null 2>&1
echo "=== host and interface"
gk --output "$S/host-plain.dill" "$HOST" || exit 1
"$X/gen_interface.sh" "$S/host-plain.dill" "$S/interface.yaml"
python3 -I - "$S/interface.yaml" <<'PY'
import sys
p = sys.argv[1]
extra = "  - library: 'package:fitzing_engine_spike/whole_app_main.dart'\n"
s = open(p).read().replace("callable:\n", "callable:\n" + extra, 1)
open(p, "w").write(s)
PY
echo "interface lines: $(wc -l < "$S/interface.yaml")"
gk --dynamic-interface "$S/interface.yaml" --output "$S/host.dill" "$HOST" || exit 1

echo "=== bytecode module"
# The engine's loader looks the module up as package:spike_dbc/spike_dbc.dart.
python3 -I - "$PK" "$S/module_packages.json" "$X/module" <<'PY2'
import json, sys
src, out, root = sys.argv[1:4]
c = json.load(open(src))
for p in c["packages"]:
    if p["rootUri"].startswith(("../", "./")) or not p["rootUri"].startswith("file:"):
        import os
        p["rootUri"] = "file://" + os.path.normpath(os.path.join(os.path.dirname(src), p["rootUri"]))
c["packages"] = [p for p in c["packages"] if p["name"] != "spike_dbc"]
c["packages"].append({"name": "spike_dbc", "rootUri": "file://" + root, "packageUri": "lib/", "languageVersion": "3.11"})
json.dump(c, open(out, "w"))
PY2
(cd "$DBC" && "$D" run --verbosity=error bin/dart2bytecode.dart --platform "$PLAT" --target flutter \
  --packages "$S/module_packages.json" --import-dill "$S/host.dill" ${VALIDATE:+--validate "$S/interface.yaml"} \
  -Ddart.vm.profile=false -Ddart.vm.product=true \
  --output "$E/assets/whole_app.fitzingdbc" "package:spike_dbc/spike_dbc.dart") || exit 1
ls -l "$E/assets/whole_app.fitzingdbc" | awk '{print $5" bytes"}'

echo "=== iOS release with local engine"
df -h ~ | tail -1 | awk '{print "free before build:",$4}'
flutter build ios --release -t lib/whole_app_main.dart \
  --local-engine=ios_release --local-engine-host=host_release_arm64 \
  --local-engine-src-path="$EN" \
  --extra-front-end-options="--dynamic-interface=$S/interface.yaml" \
  --dart-define=FITZING_ENGINE_REVISION=425cfb54d01a9472b3e81d9e76fd63a4a44cfbcb 2>&1 | tail -6
APP="$E/build/ios/iphoneos/Runner.app"
[[ -d "$APP" ]] || { echo "no Runner.app"; exit 1; }
echo "App binary: $(ls -l "$APP/Frameworks/App.framework/App" | awk '{print $5}') bytes"
df -h ~ | tail -1 | awk '{print "free after build:",$4}'

launch() {
  perl -e 'alarm shift; exec @ARGV' "$1" xcrun devicectl device process launch --console --terminate-existing \
    --device "$DEVICE" "$BUNDLE" 2>&1 | grep -E 'WholeApp|Fitzing|rror|xception|Unhandled|Failed' | cut -c1-220 | grep -v 'widget rebuilt count' | head -50
}
echo "=== install (clean, so old staged bytecode cannot run)"
xcrun devicectl device uninstall app --device "$DEVICE" "$BUNDLE" 2>&1 | tail -1 | cut -c1-120
xcrun devicectl device install app --device "$DEVICE" "$APP" 2>&1 | tail -2 | cut -c1-160
echo "=== first launch (compiled, stages bytecode)"
launch 20
echo "=== second launch (should run bytecode)"
launch 25
echo "=== third launch (should run bytecode again)"
launch 15
echo DONE
