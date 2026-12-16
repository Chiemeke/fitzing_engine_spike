#!/usr/bin/env bash
# Build iOS release engine after a successful monorepo sync_engine.sh.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)" # resolve before any cd
ROOT="${FITZING_ENGINE_ROOT:-$HOME/Documents/fitzing_flutter_engine}"
MONO="$ROOT/src/flutter"
SRC="$MONO/engine/src"
export PATH="${FITZING_DEPOT_TOOLS:-$HOME/depot_tools}:$PATH"

if [[ ! -x "$SRC/flutter/tools/gn" ]]; then
  echo "Missing $SRC/flutter/tools/gn — run scripts/sync_engine.sh first" >&2
  exit 1
fi

OVERLAY="$SCRIPT_DIR/../engine_overlay"
PATCHER="$SCRIPT_DIR/apply_engine_overlay_patches.py"
rsync -a "$OVERLAY/" "$SRC/flutter/"
echo "==> applying Fitzing source patches (BUILD.gn + FlutterEngine.mm)"
python3 "$PATCHER" "$SRC/flutter"

# Xcode SDK symlinks
PRE="$SRC/flutter/prebuilts"
if [[ "$(uname)" == Darwin ]]; then
  mkdir -p "$PRE/SDKs" "$PRE/Platforms"
  XCODE="$(xcode-select -p)"
  ln -sfn "$(xcrun --sdk macosx --show-sdk-path)" "$PRE/SDKs/MacOSX.sdk"
  ln -sfn "$(xcrun --sdk iphoneos --show-sdk-path)" "$PRE/SDKs/iPhoneOS.sdk"
  ln -sfn "$(xcrun --sdk iphonesimulator --show-sdk-path)" "$PRE/SDKs/iPhoneSimulator.sdk"
  ln -sfn "$XCODE/Toolchains/XcodeDefault.xctoolchain" "$PRE/SDKs/XcodeDefault.xctoolchain"
  ln -sfn "$XCODE/Platforms/MacOSX.platform" "$PRE/Platforms/MacOSX.platform"
  ln -sfn "$XCODE/Platforms/iPhoneOS.platform" "$PRE/Platforms/iPhoneOS.platform"
  ln -sfn "$XCODE/Platforms/iPhoneSimulator.platform" "$PRE/Platforms/iPhoneSimulator.platform"
fi

cd "$SRC"
# --dart-dynamic-modules enables Dart's JIT-free DBC3 interpreter alongside AOT.
./flutter/tools/gn --ios --runtime-mode=release --no-rbe --no-dart-version-git-info \
  --dart-dynamic-modules
OUT=out/ios_release
[[ -d out/ios_release_arm64 ]] && OUT=out/ios_release_arm64
echo "==> ninja -C $OUT (long; dart dynamic modules ON)"
# 16GB hosts: prefer -j1 for LTO link; override with NINJA_J=4 etc.
NINJA_J="${NINJA_J:-1}"
ninja -C "$OUT" -j"$NINJA_J"
echo "Built $SRC/$OUT"

# VM / DDM changes rewrite the Dart snapshot hash. Flutter AOT-compiles the
# app with gen_snapshot discovered under ios_release — keep it in lockstep.
echo "==> ensure ios-targeting gen_snapshot matches this engine"
NINJA_J="${NINJA_J:-2}" bash "$SCRIPT_DIR/ensure_ios_gen_snapshots.sh"

