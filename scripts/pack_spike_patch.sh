#!/usr/bin/env bash
# Emit FZBC spike bytecode and pack a signed .swoop for device tests.
set -euo pipefail

SPIKE_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BACKEND="${SWOOP_BACKEND:-/Users/dnuel/Documents/fitzing_backend}"
ENGINE_REV="${SWOOP_ENGINE_REVISION:-425cfb54d01a9472b3e81d9e76fd63a4a44cfbcb}"
VERSION="${SWOOP_APP_VERSION:-1.0.0+1}"
PLATFORM="${1:-ios}"
ABI="${2:-arm64}"
KEY="${SWOOP_PATCH_KEY:-$HOME/.swoop/signing_key.pem}"
OUT_BC="${TMPDIR:-/tmp}/spike.bc"
OUT_PATCH="${TMPDIR:-/tmp}/spike.swoop"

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
cp "$OUT_PATCH" /tmp/spike.swoop
mkdir -p "$SPIKE_ROOT/assets"
cp "$OUT_PATCH" "$SPIKE_ROOT/assets/spike.swoop"

echo "Packed $OUT_PATCH"
echo "Also: /tmp/spike.swoop and assets/spike.swoop"
