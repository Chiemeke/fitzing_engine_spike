#!/usr/bin/env bash
# Writes a dynamic interface exposing every Flutter library present in a host dill.
# Usage: gen_interface.sh <plain-host.dill> <output.yaml>
set -euo pipefail
DILL="$1"; OUT="$2"
FLUTTER_SRC="${FLUTTER_SRC:-$HOME/Documents/flutter/packages/flutter/lib/src}"
libs() {
  for d in core async collection convert math typed_data ui; do echo "  - library: 'dart:$d'"; done
  strings -a "$DILL" | grep -oE 'package:flutter/src/[a-zA-Z0-9_/]+\.dart' | sort -u \
    | grep -v '_web\.dart$' | grep -v 'src/web\.dart$' | grep -v 'dart_plugin_registrant' | while read -r uri; do
    # `part of` files are not libraries of their own.
    grep -q '^part of' "$FLUTTER_SRC/${uri#package:flutter/src/}" 2>/dev/null && continue
    echo "  - library: '$uri'"
  done
}
{ echo 'callable:'; libs; echo 'extendable:'; libs; echo 'can-be-overridden:'; libs; } > "$OUT"
