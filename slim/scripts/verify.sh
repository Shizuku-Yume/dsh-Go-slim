#!/usr/bin/env bash
# Refuse to publish an APK that is not what we meant to build.
#
#   BUILD_TOOLS=<dir with apksigner, aapt2> scripts/verify.sh <apk> <owner/repo> [max-mb]
set -euo pipefail

apk=${1:?apk}
repo=${2:?owner/repo}
max_mb=${3:-130}
: "${BUILD_TOOLS:?}"

"$BUILD_TOOLS/apksigner" verify "$apk" >/dev/null
"$BUILD_TOOLS/aapt2" dump badging "$apk" | sed -n '/^package:/p'

manifest_xml=$("$BUILD_TOOLS/aapt2" dump xmltree "$apk" --file AndroidManifest.xml)
for component in PushRelayService PushRelayBootReceiver; do
  if ! grep -q "$component" <<< "$manifest_xml"; then
    echo "verify: $component not found in AndroidManifest.xml" >&2
    exit 1
  fi
done

# No `grep -q` in a pipeline: under pipefail it ends the writer early (SIGPIPE) and the
# pipeline then reports failure even on a match.
runtime_archives=$(unzip -Z1 "$apk" | grep -cE '^assets/runtime/[^/]+\.tar\.(xz|gz)$' || true)
if ((runtime_archives > 0)); then
  echo "verify: a runtime archive is packaged" >&2; exit 1
fi
# The updater's repo is a compile-time string inside the Dart snapshot; the folded
# API URL proves the constant reached the code that builds requests.
updater_hits=$(unzip -p "$apk" lib/arm64-v8a/libapp.so | grep -acF "repos/$repo/releases/latest" || true)
if ((updater_hits == 0)); then
  echo "verify: 'repos/$repo/releases/latest' not found in libapp.so; the updater would still ask upstream" >&2; exit 1
fi
size_mb=$(( $(stat -c %s "$apk") / 1048576 ))
echo "verify: ok, ${size_mb} MB"
((size_mb <= max_mb)) || { echo "verify: ${size_mb} MB > ${max_mb} MB" >&2; exit 1; }
