#!/usr/bin/env bash
# Align local-engine Android Maven POM/metadata artifact versions with the
# Flutter SDK engine.stamp (and Fitzing pin). Required because gn
# --no-dart-version-git-info stamps engine_version with the framework hash
# (e.g. db50e201…), while flutter_contacts and Flutter's cache use
# bin/cache/engine.stamp (425cfb54…). Mismatch → assembleRelease cannot
# resolve io.flutter:flutter_embedding_release.
set -euo pipefail

ROOT="${FITZING_ENGINE_ROOT:-$HOME/Documents/fitzing_flutter_engine}"
SRC="$ROOT/src/flutter/engine/src"
FLUTTER_SDK="${FLUTTER_ROOT:-$HOME/Documents/flutter}"
REV="${FITZING_ENGINE_REVISION:-}"
if [[ -z "$REV" && -f "$FLUTTER_SDK/bin/cache/engine.stamp" ]]; then
  REV="$(tr -d '[:space:]' < "$FLUTTER_SDK/bin/cache/engine.stamp")"
fi
REV="${REV:-425cfb54d01a9472b3e81d9e76fd63a4a44cfbcb}"

if [[ -d "$SRC/out/android_release_arm64" ]]; then
  ANDROID_OUT="$SRC/out/android_release_arm64"
elif [[ -d "$SRC/out/android_release" ]]; then
  ANDROID_OUT="$SRC/out/android_release"
else
  echo "Missing android_release(_arm64) under $SRC/out" >&2
  exit 1
fi

python3 - "$ANDROID_OUT" "$REV" <<'PY'
import re, sys
from pathlib import Path
out = Path(sys.argv[1])
rev = sys.argv[2]
want = f"1.0.0-{rev}"
files = [
    out / "flutter_embedding_release.pom",
    out / "flutter_embedding_release.maven-metadata.xml",
    out / "arm64_v8a_release.pom",
    out / "arm64_v8a_release.maven-metadata.xml",
    out / "armeabi_v7a_release.pom",
    out / "armeabi_v7a_release.maven-metadata.xml",
    out / "x86_64_release.pom",
    out / "x86_64_release.maven-metadata.xml",
]
pat = re.compile(r"1\.0\.0-[0-9a-f]{40}")
changed = 0
for f in files:
    if not f.is_file():
        continue
    text = f.read_text()
    new, n = pat.subn(want, text)
    if n and new != text:
        f.write_text(new)
        changed += 1
        print(f"aligned {f.name} -> {want} ({n} replacements)")
    else:
        print(f"ok {f.name}")
print(f"ensure_android_maven_engine_rev: {changed} file(s) updated under {out}")
PY
