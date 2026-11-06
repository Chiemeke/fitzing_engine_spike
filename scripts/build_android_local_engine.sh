#!/usr/bin/env bash
# Build Android release engine after a successful monorepo sync_engine.sh.
set -euo pipefail
ROOT="${FITZING_ENGINE_ROOT:-$HOME/Documents/fitzing_flutter_engine}"
MONO="$ROOT/src/flutter"
SRC="$MONO/engine/src"
export PATH="${FITZING_DEPOT_TOOLS:-$HOME/depot_tools}:$PATH"
export ANDROID_SDK_ROOT="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-$HOME/Library/Android/sdk}}"
export ANDROID_HOME="${ANDROID_HOME:-$ANDROID_SDK_ROOT}"

if [[ ! -x "$SRC/flutter/tools/gn" ]]; then
  echo "Missing $SRC/flutter/tools/gn — run scripts/sync_engine.sh first" >&2
  exit 1
fi

if [[ ! -d "$ANDROID_SDK_ROOT" ]]; then
  echo "Missing Android SDK at $ANDROID_SDK_ROOT" >&2
  exit 1
fi

OVERLAY="$(cd "$(dirname "$0")/.." && pwd)/engine_overlay"
PATCHER="$(cd "$(dirname "$0")" && pwd)/apply_engine_overlay_patches.py"
rsync -a "$OVERLAY/" "$SRC/flutter/"
echo "==> applying Fitzing source patches (BUILD.gn + flutter_main / shell_holder)"
python3 "$PATCHER" "$SRC/flutter"

# Xcode SDK symlinks still needed on Darwin hosts for host_toolchain pieces.
PRE="$SRC/flutter/prebuilts"
if [[ "$(uname)" == Darwin ]]; then
  mkdir -p "$PRE/SDKs" "$PRE/Platforms"
  XCODE="$(xcode-select -p)"
  ln -sfn "$(xcrun --sdk macosx --show-sdk-path)" "$PRE/SDKs/MacOSX.sdk"
  ln -sfn "$XCODE/Toolchains/XcodeDefault.xctoolchain" "$PRE/SDKs/XcodeDefault.xctoolchain"
  ln -sfn "$XCODE/Platforms/MacOSX.platform" "$PRE/Platforms/MacOSX.platform"
fi

cd "$SRC"
# --dart-dynamic-modules enables Dart's JIT-free DBC3 interpreter alongside AOT.
./flutter/tools/gn --android --runtime-mode=release --no-rbe --no-dart-version-git-info \
  --dart-dynamic-modules
OUT=out/android_release
[[ -d out/android_release_arm64 ]] && OUT=out/android_release_arm64
echo "==> ninja -C $OUT (long; dart dynamic modules ON)"
# 16GB hosts: prefer -j1 for LTO link; override with NINJA_J=4 etc.
NINJA_J="${NINJA_J:-1}"
ninja -C "$OUT" -j"$NINJA_J"
echo "Built $SRC/$OUT"

# VM / DDM changes rewrite the Dart snapshot hash. Flutter AOT-compiles the
# app with gen_snapshot under android_release/darwin-x64 — keep it in lockstep.
echo "==> ensure android-targeting gen_snapshot matches this engine"
NINJA_J="${NINJA_J:-2}" bash "$(cd "$(dirname "$0")" && pwd)/ensure_android_gen_snapshots.sh"

echo "==> align Maven embedding POM versions with Flutter engine.stamp"
bash "$(cd "$(dirname "$0")" && pwd)/ensure_android_maven_engine_rev.sh"

echo "OK: flutter --local-engine=android_release_arm64 --local-engine-host=host_release_arm64"
