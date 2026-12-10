#!/usr/bin/env bash
# Release arm64 build without tooling/build-apk.sh (that script insists on the runtime
# archive and libtawcroot.so, neither of which a remote-only build has).
#
#   scripts/build.sh <src-checkout> <version>      flutter and the Android SDK on PATH
#
# Same flags as build-apk.sh, plus the three that cut the updater off from upstream's
# own servers (dl.chimneys.ai feed, its file mirror, the public accelerators): without
# them the app would be offered upstream's APK, which cannot install over ours.
set -euo pipefail

src=${1:?source checkout}
ver=${2:?version}

pubver=$(sed -n 's/^version:[[:space:]]*\([^+[:space:]]*\).*/\1/p' "$src/app/pubspec.yaml")
[[ $pubver == "$ver" ]] || { echo "build: pubspec says $pubver, release is $ver" >&2; exit 1; }
code=$(python3 "$src/tooling/build_number.py")

cd "$src/app"
df -h . || true
if ! flutter build apk --release --flavor arm64 --target-platform android-arm64 \
  --build-name "$ver" --build-number "$code" \
  "--dart-define=DSH_APP_VERSION=$ver+$code" \
  --dart-define=DSH_UPDATE_MIRROR= \
  --dart-define=DSH_UPDATE_FEED= \
  --dart-define=DSH_UPDATE_MIRRORS= \
  --dart-define=DSH_SLIM=true; then
  df -h . || true
  (cd android && ./gradlew assembleArm64Release --stacktrace) || true
  exit 1
fi
ls -l build/app/outputs/flutter-apk/app-arm64-release.apk
