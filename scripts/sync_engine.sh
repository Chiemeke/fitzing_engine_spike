#!/usr/bin/env bash
# Sync Flutter engine at the monorepo pin (Flutter 3.41.6 / engine 425cfb54…).
#
# Correct layout (Flutter monorepo + standard.gclient name: "."):
#   $FITZING_ENGINE_ROOT/src/flutter                 ← flutter/flutter @ pin
#   $FITZING_ENGINE_ROOT/src/flutter/engine/src/…    ← gn root + third_party
#
# Do NOT put .gclient at $FITZING_ENGINE_ROOT with name "src/flutter" — that
# drops deps under $ROOT/engine/… and breaks gclient_gn_args path checks.
#
# Usage:
#   ./scripts/sync_engine.sh
#   FITZING_ENGINE_ROOT=~/Documents/fitzing_flutter_engine ./scripts/sync_engine.sh
set -euo pipefail

ROOT="${FITZING_ENGINE_ROOT:-$HOME/Documents/fitzing_flutter_engine}"
DEPOT_TOOLS="${FITZING_DEPOT_TOOLS:-$HOME/depot_tools}"
FLUTTER_REV="${FITZING_FLUTTER_REVISION:-db50e20168db8fee486b9abf32fc912de3bc5b6a}"
ENGINE_REV="${FITZING_ENGINE_REVISION:-425cfb54d01a9472b3e81d9e76fd63a4a44cfbcb}"

echo "==> depot_tools: $DEPOT_TOOLS"
if [[ ! -d "$DEPOT_TOOLS/.git" ]]; then
  git clone https://chromium.googlesource.com/chromium/tools/depot_tools.git "$DEPOT_TOOLS"
fi
export PATH="$DEPOT_TOOLS:$PATH"

mkdir -p "$ROOT/src"
MONO="$ROOT/src/flutter"

# Neutralize a mistaken parent .gclient (name: src/flutter) if present.
if [[ -f "$ROOT/.gclient" ]] && grep -q 'src/flutter' "$ROOT/.gclient"; then
  echo "==> moving wrong-layout $ROOT/.gclient aside"
  mv "$ROOT/.gclient" "$ROOT/.gclient.wrong_layout.bak"
  mv "$ROOT/.gclient_entries" "$ROOT/.gclient_entries.wrong_layout.bak" 2>/dev/null || true
fi

if [[ ! -d "$MONO/.git" ]]; then
  echo "==> cloning flutter/flutter into $MONO"
  git clone --filter=blob:none https://github.com/flutter/flutter.git "$MONO"
fi

echo "==> checkout $FLUTTER_REV"
git -C "$MONO" fetch --depth=1 origin "$FLUTTER_REV" || git -C "$MONO" fetch origin "$FLUTTER_REV"
git -C "$MONO" checkout --force "$FLUTTER_REV"

EV="$(tr -d '[:space:]' < "$MONO/bin/internal/engine.version" 2>/dev/null || true)"
if [[ -n "$EV" && "$EV" != "$ENGINE_REV" ]]; then
  echo "WARN: engine.version=$EV expected $ENGINE_REV" >&2
fi

echo "==> writing monorepo .gclient (name: .)"
cp "$MONO/engine/scripts/standard.gclient" "$MONO/.gclient"

echo "==> gclient sync (multi-GB; logs to /tmp/mono_gclient_sync.log if redirected)"
(cd "$MONO" && gclient sync --no-history -j8)

ENGINE_SRC="$MONO/engine/src/flutter"
echo "==> engine sources: $ENGINE_SRC"

OVERLAY="$(cd "$(dirname "$0")/.." && pwd)/engine_overlay"
PATCHER="$(cd "$(dirname "$0")" && pwd)/apply_engine_overlay_patches.py"
if [[ -d "$OVERLAY" && -d "$ENGINE_SRC" ]]; then
  echo "==> applying Fitzing engine_overlay"
  rsync -a "$OVERLAY/" "$ENGINE_SRC/"
  echo "==> applying Fitzing source patches (BUILD.gn + FlutterEngine.mm)"
  python3 "$PATCHER" "$ENGINE_SRC"
fi

# Xcode SDK symlinks for local (non-LUCI) gn — real dirs only, never escape-links for third_party
PRE="$ENGINE_SRC/prebuilts"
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

echo "==> done. Next:"
echo "  ./scripts/build_ios_local_engine.sh"
echo "  # or:"
echo "  cd $MONO/engine/src && ./flutter/tools/gn --ios --runtime-mode=release --no-rbe --no-dart-version-git-info && ninja -C out/ios_release"
