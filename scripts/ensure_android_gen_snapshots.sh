#!/usr/bin/env bash
# Keep Android AOT gen_snapshot in sync with android_release after VM / DDM changes.
#
# Crash signature if skipped:
#   Wrong full snapshot version, expected '<android_hash>' found '<stale_hash>'
#
# Flutter --local-engine looks under:
#   out/android_release/darwin-x64/gen_snapshot
# (even on Apple Silicon — flutter_tools remaps darwin_arm64 → darwin_x64).
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)" # resolve before any cd

ROOT="${SWOOP_ENGINE_ROOT:-$HOME/Documents/swoop_engine}"
SRC="$ROOT/src/flutter/engine/src"
export PATH="${SWOOP_DEPOT_TOOLS:-$HOME/depot_tools}:$PATH"

ANDROID_OUT="${SWOOP_ANDROID_OUT:-}"
if [[ -z "$ANDROID_OUT" ]]; then
  if [[ -d "$SRC/out/android_release_arm64" ]]; then
    ANDROID_OUT="$SRC/out/android_release_arm64"
  else
    ANDROID_OUT="$SRC/out/android_release"
  fi
fi
HOST_OUT="${SWOOP_HOST_OUT:-$SRC/out/host_release_arm64}"
NINJA_J="${NINJA_J:-2}"

if [[ ! -d "$ANDROID_OUT" ]]; then
  echo "Missing $ANDROID_OUT — run scripts/build_android_local_engine.sh first" >&2
  exit 1
fi

cd "$SRC"

echo "==> gn host_release_arm64 with --dart-dynamic-modules (match android)"
./flutter/tools/gn --runtime-mode=release --no-rbe --no-dart-version-git-info \
  --dart-dynamic-modules --mac-cpu=arm64

echo "==> ninja host gen_snapshot + macos wrappers (-j$NINJA_J)"
ninja -C "$HOST_OUT" -j"$NINJA_J" gen_snapshot create_macos_gen_snapshots

echo "==> ninja android_release gen_snapshot wrappers (-j$NINJA_J)"
# create_macos_gen_snapshots → universal/gen_snapshot (android target name).
# :gen_snapshot zip is optional; Flutter local-engine uses the unzipped path.
ninja -C "$ANDROID_OUT" -j"$NINJA_J" \
  //flutter/lib/snapshot:create_macos_gen_snapshots \
  //flutter/shell/platform/android:gen_snapshot || \
ninja -C "$ANDROID_OUT" -j"$NINJA_J" create_macos_gen_snapshots || true

# Prefer android-out universal (targets android ABI); fall back to host artifacts.
SRC_SNAP=""
for candidate in \
  "$ANDROID_OUT/universal/gen_snapshot" \
  "$ANDROID_OUT/clang_x64/gen_snapshot" \
  "$ANDROID_OUT/artifacts_x64/gen_snapshot" \
  "$ANDROID_OUT/artifacts_arm64/gen_snapshot" \
  "$HOST_OUT/artifacts_x64/gen_snapshot" \
  "$HOST_OUT/universal/gen_snapshot"
do
  if [[ -x "$candidate" ]]; then
    # Prefer a binary that mentions an Android target triple.
    if grep -qaE 'android_(arm64|arm|x64)|android-arm' "$candidate"; then
      SRC_SNAP="$candidate"
      break
    fi
    # Keep first executable as weak fallback.
    if [[ -z "${SRC_SNAP_FALLBACK:-}" ]]; then
      SRC_SNAP_FALLBACK="$candidate"
    fi
  fi
done

if [[ -z "$SRC_SNAP" ]]; then
  SRC_SNAP="${SRC_SNAP_FALLBACK:-}"
fi

if [[ -z "$SRC_SNAP" ]]; then
  echo "Could not find an android-targeting gen_snapshot" >&2
  exit 1
fi

echo "==> install Flutter-discoverable darwin-x64/gen_snapshot from $SRC_SNAP"
mkdir -p "$ANDROID_OUT/darwin-x64"
cp -f "$SRC_SNAP" "$ANDROID_OUT/darwin-x64/gen_snapshot"
chmod +x "$ANDROID_OUT/darwin-x64/gen_snapshot"

# Also keep universal/ in place for zip_bundle / tooling that expects it.
mkdir -p "$ANDROID_OUT/universal"
[[ "$SRC_SNAP" -ef "$ANDROID_OUT/universal/gen_snapshot" ]] || \
  cp -f "$SRC_SNAP" "$ANDROID_OUT/universal/gen_snapshot"
chmod +x "$ANDROID_OUT/universal/gen_snapshot"

libflutter=""
for cand in \
  "$ANDROID_OUT/libflutter.so" \
  "$ANDROID_OUT/clang_arm64/libflutter.so" \
  "$ANDROID_OUT/lib.stripped/libflutter.so"
do
  if [[ -f "$cand" ]]; then
    libflutter="$cand"
    break
  fi
done

feat_eng=""
feat_snap=$(strings "$ANDROID_OUT/darwin-x64/gen_snapshot" \
  | grep -oE '[0-9a-f]{32}product' | head -1 || true)
if [[ -n "$libflutter" ]]; then
  feat_eng=$(strings "$libflutter" \
    | grep -oE '[0-9a-f]{32}product' | head -1 || true)
fi
hash_eng=${feat_eng%product}
hash_snap=${feat_snap%product}

echo "android libflutter hash: ${hash_eng:-unknown}"
echo "gen_snapshot hash:       ${hash_snap:-unknown}"
if [[ -n "$hash_eng" && -n "$hash_snap" && "$hash_eng" != "$hash_snap" ]]; then
  echo "ERROR: snapshot hash mismatch — App will abort on launch" >&2
  exit 1
fi

echo "==> align Maven embedding POM versions with Flutter engine.stamp"
bash "$SCRIPT_DIR/ensure_android_maven_engine_rev.sh"

echo "OK: android_release darwin-x64/gen_snapshot ready for flutter --local-engine=android_release"
