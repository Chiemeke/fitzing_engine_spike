#!/usr/bin/env bash
# Emit FZBC spike bytecode and pack a signed .fitzingpatch for device tests.
set -euo pipefail

SPIKE_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BACKEND="${FITZING_BACKEND:-/Users/dnuel/Documents/fitzing_backend}"
ENGINE_REV="${FITZING_ENGINE_REVISION:-425cfb54d01a9472b3e81d9e76fd63a4a44cfbcb}"
VERSION="${FITZING_APP_VERSION:-1.0.0+1}"
PLATFORM="${1:-ios}"
ABI="${2:-arm64}"
KEY="${FITZING_PATCH_KEY:-$HOME/.fitzing/patch_ed25519.pem}"
OUT_BC="${TMPDIR:-/tmp}/spike.bc"
OUT_PATCH="${TMPDIR:-/tmp}/spike.fitzingpatch"

cd "$SPIKE_ROOT"
dart pub get
dart run tools/emit_spike_bc.dart --out "$OUT_BC"

node "$BACKEND/scripts/pack-fitzing-patch.mjs" \
  --engine "$ENGINE_REV" \
  --version "$VERSION" \
  --platform "$PLATFORM" \
  --abi "$ABI" \
  --bytecode "$OUT_BC" \
  --key "$KEY" \
  --out "$OUT_PATCH"

# Stable paths for device assets + admin upload.
cp "$OUT_PATCH" /tmp/spike.fitzingpatch
mkdir -p "$SPIKE_ROOT/assets"
cp "$OUT_PATCH" "$SPIKE_ROOT/assets/spike.fitzingpatch"

echo "Packed $OUT_PATCH"
echo "Also: /tmp/spike.fitzingpatch and assets/spike.fitzingpatch"
