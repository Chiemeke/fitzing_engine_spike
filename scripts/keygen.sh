#!/usr/bin/env bash
# Generate an Ed25519 patch-signing key (or reprint the public hex of an existing one).
set -euo pipefail

KEY="${1:-$HOME/.swoop/signing_key.pem}"

if [[ -e "$KEY" ]]; then
  echo "Key already exists, not overwriting: $KEY"
else
  mkdir -p "$(dirname "$KEY")"
  openssl genpkey -algorithm ed25519 -out "$KEY"
  chmod 600 "$KEY"
  echo "Created new Ed25519 key: $KEY"
fi

HEX=$(openssl pkey -in "$KEY" -pubout -outform DER | tail -c 32 | xxd -p -c 64)
echo "Public key (hex): $HEX"
echo "Keep $KEY private. Put the public hex into your app and pass it to PatchApplier / verifySignature."
