#!/usr/bin/env bash
# Compile packages/spike_dbc → assets/spike.fitzingdbc (DBC3).
set -euo pipefail
SPIKE_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ENGINE_ROOT="${FITZING_ENGINE_ROOT:-$HOME/Documents/fitzing_flutter_engine}"
DBC_PKG="$ENGINE_ROOT/src/flutter/engine/src/flutter/third_party/dart/pkg/dart2bytecode"
PLATFORM="${FITZING_VM_PLATFORM:-$ENGINE_ROOT/src/flutter/engine/src/out/host_release_arm64/vm_platform.dill}"
DART="${FITZING_DART:-$HOME/Documents/flutter/bin/cache/dart-sdk/bin/dart}"
SRC="$SPIKE_ROOT/packages/spike_dbc/lib/spike_dbc.dart"
OUT="$SPIKE_ROOT/assets/spike.fitzingdbc"

if [[ ! -f "$PLATFORM" ]]; then
  echo "Missing vm_platform.dill at $PLATFORM — build host_release_arm64 first" >&2
  exit 1
fi
if [[ ! -f "$SRC" ]]; then
  echo "Missing $SRC" >&2
  exit 1
fi

mkdir -p "$SPIKE_ROOT/assets"
(cd "$DBC_PKG" && "$DART" pub get >/dev/null)
"$DART" run --verbosity=error "$DBC_PKG/bin/dart2bytecode.dart" \
  --platform "$PLATFORM" \
  --output "$OUT" \
  "$SRC"
echo "Wrote $OUT ($(wc -c <"$OUT") bytes)"
