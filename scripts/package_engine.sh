#!/usr/bin/env bash
# Package the built engine files a developer needs for
#   flutter build ... --local-engine=<target> --local-engine-host=host_release_arm64 \
#     --local-engine-src-path=<extracted dir>
# and for dart2bytecode. Ships no engine source.
# Usage: package_engine.sh <engine_src> <ios|android> <out.tar.gz>
# Needs FITZING_DART2BYTECODE=<standalone dart2bytecode exe>.
set -euo pipefail

ENGINE_SRC="$1"
PLATFORM="$2"
OUT="$3"
DART2BYTECODE="${FITZING_DART2BYTECODE:?set FITZING_DART2BYTECODE to the dart2bytecode exe}"

cd "$ENGINE_SRC"

# Same target-dir choice as build_*_local_engine.sh.
case "$PLATFORM" in
  ios)
    target=out/ios_release
    [[ -d out/ios_release_arm64 ]] && target=out/ios_release_arm64
    files=(Flutter.xcframework Flutter.framework flutter_patched_sdk
           gen_snapshot_arm64 universal/gen_snapshot_arm64 artifacts_arm64/gen_snapshot_arm64)
    ;;
  android)
    target=out/android_release
    [[ -d out/android_release_arm64 ]] && target=out/android_release_arm64
    # Maven repo jars/poms sit at the top of the target dir.
    files=(flutter_patched_sdk universal/gen_snapshot)
    while IFS= read -r f; do files+=("$(basename "$f")"); done < <(
      find "$target" -maxdepth 1 \( -name '*.jar' -o -name '*.pom' -o -name '*.maven-metadata.xml' \))
    ;;
  *)
    echo "platform must be ios or android, got: $PLATFORM" >&2
    exit 1
    ;;
esac

# Host tools the flutter tool reads from --local-engine-host.
host=out/host_release_arm64
hostfiles=(dart-sdk flutter_patched_sdk vm_platform.dill gen_snapshot gen/dart-pkg/sky_engine)

items=()
for f in "${files[@]}"; do items+=("$target/$f"); done
for f in "${hostfiles[@]}"; do items+=("$host/$f"); done
for p in "${items[@]}"; do
  [[ -e "$p" ]] || { echo "missing $p" >&2; exit 1; }
done

stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/bin"
cp "$DART2BYTECODE" "$stage/bin/dart2bytecode"
cat > "$stage/fitzing-engine.json" <<EOF
{
  "flutter_version": "${FLUTTER_VERSION:-unknown}",
  "engine_revision": "${FITZING_ENGINE_REVISION:-unknown}",
  "platform": "$PLATFORM",
  "target_out": "$target",
  "host_out": "$host"
}
EOF

# -h stores the bytes behind any symlink (e.g. gen_snapshot_arm64) instead of a dangling link.
tar -chzf "$OUT" "${items[@]}" -C "$stage" bin fitzing-engine.json
ls -lh "$OUT"
