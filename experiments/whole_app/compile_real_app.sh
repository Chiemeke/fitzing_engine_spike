#!/usr/bin/env bash
# Compile-only check: can the real app's lib/ become one bytecode module?
# The host is Flutter plus every third-party package the app imports. The
# module is all of package:fitzing. Writes only to <work-dir>.
# Usage: compile_real_app.sh <work-dir> [app-root]
set -uo pipefail
S="$1"; APP="${2:-$HOME/Documents/fitzing_mobile_app}"
X="$(cd "$(dirname "$0")" && pwd)"
EN="$HOME/Documents/fitzing_flutter_engine/src/flutter/engine/src"
OUT="$EN/out/host_release_arm64"
PLAT="$OUT/flutter_patched_sdk/platform_strong.dill"
PK="$APP/.dart_tool/package_config.json"
D="$HOME/Documents/flutter/bin/cache/dart-sdk/bin/dart"
DBC="$EN/flutter/third_party/dart/pkg/dart2bytecode"
mkdir -p "$S"

gk() {
  "$OUT/dart-sdk/bin/dartaotruntime" "$OUT/dart-sdk/bin/snapshots/gen_kernel_aot.dart.snapshot" \
    --platform "$PLAT" --packages "$PK" --target flutter --no-aot --no-embed-sources \
    -Ddart.vm.profile=false -Ddart.vm.product=true "$@"
}

echo "=== app size"
echo "dart files: $(find "$APP/lib" -name '*.dart' | wc -l | tr -d ' ')  lines: $(find "$APP/lib" -name '*.dart' -print0 | xargs -0 cat | wc -l | tr -d ' ')"

echo "=== third-party barrel"
BARREL="$S/deps_barrel.dart"
{
  grep -rhoE "^(import|export) 'package:[^']+'" "$APP/lib" --include='*.dart' \
    | grep -oE "package:[^']+" | grep -v '^package:fitzing/' | sort -u \
    | awk '{ printf "import \x27%s\x27 as p%d;\n", $0, NR }'
  echo 'void main() {}'
} > "$BARREL"
echo "imports: $(grep -c '^import' "$BARREL")"

echo "=== plain host"
gk --output "$S/deps-plain.dill" "$BARREL" > "$S/plain.log" 2>&1; echo "rc=$?"
head -20 "$S/plain.log" | cut -c1-220
[[ -f "$S/deps-plain.dill" ]] || exit 1

echo "=== interface"
SDK_PACKAGES="$EN/flutter/third_party/dart/.dart_tool/package_config.json"
"$D" run --verbosity=error --packages="$SDK_PACKAGES" "$X/list_libs.dart" "$S/deps-plain.dill" \
  | grep -v 'deps_barrel' > "$S/libs.txt"
echo "libraries: $(wc -l < "$S/libs.txt")"
libs() {
  for d in core async collection convert math typed_data ui io isolate developer ffi; do
    echo "  - library: 'dart:$d'"
  done
  sed "s/.*/  - library: '&'/" "$S/libs.txt"
}
{ echo 'callable:'; libs; echo 'extendable:'; libs; echo 'can-be-overridden:'; libs; } > "$S/interface.yaml"

echo "=== host with interface"
gk --dynamic-interface "$S/interface.yaml" --output "$S/deps.dill" "$BARREL" > "$S/host.log" 2>&1; echo "rc=$?"
head -20 "$S/host.log" | cut -c1-220
ls -l "$S/deps.dill" | awk '{print $5" bytes"}'

echo "=== module: all of lib/"
START=$(date +%s)
(cd "$DBC" && "$D" run --verbosity=error bin/dart2bytecode.dart --platform "$PLAT" --target flutter \
  --packages "$PK" --import-dill "$S/deps.dill" --validate "$S/interface.yaml" \
  -Ddart.vm.profile=false -Ddart.vm.product=true \
  --output "$S/app.fitzingdbc" "$APP/lib/main.dart") > "$S/module.log" 2>&1
echo "rc=$?  seconds=$(( $(date +%s) - START ))"
ls -l "$S/app.fitzingdbc" 2>/dev/null | awk '{print $5" bytes"}'
[[ -f "$S/app.fitzingdbc" ]] && echo "gzipped: $(gzip -9c "$S/app.fitzingdbc" | wc -c | tr -d ' ') bytes"
echo "error lines: $(grep -c ' Error: ' "$S/module.log")"
echo "--- errors by kind"
grep ' Error: ' "$S/module.log" | sed -E "s/^.* Error: //; s/'[^']*'/'X'/g" | sort | uniq -c | sort -rn | head -25 | cut -c1-170
echo "--- first errors"
grep ' Error: ' "$S/module.log" | head -12 | sed -E 's#^(\.\./)+##' | cut -c1-220
echo "--- dynamic calls per file"
grep 'Dynamic calls are not allowed' "$S/module.log" | sed -E 's#^(\.\./)+##; s/:[0-9]+:[0-9]+:.*//' | sort | uniq -c | sort -rn | head -12 | cut -c1-120
echo "--- crash?"
grep -m3 -E 'Unhandled exception|Crash when|has not been indexed' -A2 "$S/module.log" | cut -c1-220
