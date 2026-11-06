#!/usr/bin/env bash
# Keep iOS AOT gen_snapshot in sync with ios_release after VM / DDM changes.
#
# Crash signature if skipped:
#   Wrong full snapshot version, expected '<ios_hash>' found '<stale_hash>'
# Or App.framework stamped "arm64 macos" instead of "arm64 ios".
#
# Flutter --local-engine looks under out/ios_release/{.,universal,...}/gen_snapshot_arm64
# (target out dir), NOT host_release alone.
set -euo pipefail

ROOT="${FITZING_ENGINE_ROOT:-$HOME/Documents/fitzing_flutter_engine}"
SRC="$ROOT/src/flutter/engine/src"
export PATH="${FITZING_DEPOT_TOOLS:-$HOME/depot_tools}:$PATH"

IOS_OUT="${FITZING_IOS_OUT:-$SRC/out/ios_release}"
HOST_OUT="${FITZING_HOST_OUT:-$SRC/out/host_release_arm64}"
NINJA_J="${NINJA_J:-2}"

if [[ ! -d "$IOS_OUT" ]]; then
  echo "Missing $IOS_OUT — run scripts/build_ios_local_engine.sh first" >&2
  exit 1
fi

cd "$SRC"

echo "==> gn host_release_arm64 with --dart-dynamic-modules (match ios)"
./flutter/tools/gn --runtime-mode=release --no-rbe --no-dart-version-git-info \
  --dart-dynamic-modules --mac-cpu=arm64

echo "==> ninja host gen_snapshot + macos wrappers (-j$NINJA_J)"
ninja -C "$HOST_OUT" -j"$NINJA_J" gen_snapshot create_macos_gen_snapshots

echo "==> ninja ios_release gen_snapshot wrappers (iOS-targeting) (-j$NINJA_J)"
ninja -C "$IOS_OUT" -j"$NINJA_J" create_macos_gen_snapshots create_arm_gen_snapshot

# Prefer artifacts_arm64 (native arm64 host binary that *targets* ios_arm64).
SRC_SNAP=""
for candidate in \
  "$IOS_OUT/artifacts_arm64/gen_snapshot_arm64" \
  "$IOS_OUT/clang_arm64/gen_snapshot" \
  "$HOST_OUT/artifacts_arm64/gen_snapshot_arm64"
do
  if [[ -x "$candidate" ]] && strings "$candidate" | grep -q 'ios_arm64'; then
    SRC_SNAP="$candidate"
    break
  fi
done

if [[ -z "$SRC_SNAP" ]]; then
  echo "Could not find an ios_arm64-targeting gen_snapshot" >&2
  exit 1
fi

echo "==> install Flutter-discoverable gen_snapshot_arm64 from $SRC_SNAP"
mkdir -p "$IOS_OUT/universal"
cp -f "$SRC_SNAP" "$IOS_OUT/gen_snapshot_arm64"
cp -f "$SRC_SNAP" "$IOS_OUT/artifacts_arm64/gen_snapshot_arm64" 2>/dev/null || true
# universal may be fat; keep a working arm64 entry Flutter finds after '.'
if [[ -f "$IOS_OUT/universal/gen_snapshot_arm64" ]]; then
  # If universal is stale/wrong-OS, replace with thin copy (Flutter accepts it).
  if ! strings "$IOS_OUT/universal/gen_snapshot_arm64" | grep -q 'ios_arm64'; then
    cp -f "$SRC_SNAP" "$IOS_OUT/universal/gen_snapshot_arm64"
  fi
else
  cp -f "$SRC_SNAP" "$IOS_OUT/universal/gen_snapshot_arm64"
fi

# Feature strings look like: <32hex>product … arm64 ios …
feat_ios=$(strings "$IOS_OUT/Flutter.framework/Flutter" 2>/dev/null \
  | grep -oE '[0-9a-f]{32}product' | head -1 || true)
feat_snap=$(strings "$IOS_OUT/gen_snapshot_arm64" \
  | grep -oE '[0-9a-f]{32}product' | head -1 || true)
hash_ios=${feat_ios%product}
hash_snap=${feat_snap%product}

echo "ios Flutter hash:  ${hash_ios:-unknown}"
echo "gen_snapshot hash: ${hash_snap:-unknown}"
if [[ -n "$hash_ios" && -n "$hash_snap" && "$hash_ios" != "$hash_snap" ]]; then
  echo "ERROR: snapshot hash mismatch — App.framework will abort on launch" >&2
  exit 1
fi
if ! strings "$IOS_OUT/gen_snapshot_arm64" | grep -q 'ios_arm64'; then
  echo "ERROR: gen_snapshot_arm64 is not ios-targeting (saw macOS-targeting before)" >&2
  exit 1
fi

echo "OK: ios_release gen_snapshot_arm64 ready for flutter --local-engine=ios_release"
