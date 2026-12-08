#!/usr/bin/env bash
# Turn an upstream dsh-Go checkout into a remote-only, self-updating one.
#
#   scripts/prepare.sh <src-checkout> <upstream.apk> <owner/repo>
#
# 1. The in-app updater asks `updateRepo` for releases: point it at <owner/repo>.
# 2. The bundled Linux rootfs is simply never packaged. The app still needs the
#    runtime manifest and the licensed companion pack (neither is in git), so both
#    are taken from the upstream release APK.
set -euo pipefail

src=${1:?source checkout}
apk=${2:?upstream apk}
repo=${3:?owner/repo}
[[ $repo =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || { echo "prepare: bad repo '$repo'" >&2; exit 1; }

cfg="$src/app/lib/update/update_config.dart"
sed -i "s#^const updateRepo = '[^']*';#const updateRepo = '$repo';#" "$cfg"
grep -qx "const updateRepo = '$repo';" "$cfg" || { echo "prepare: updateRepo line not found in $cfg; upstream changed it" >&2; exit 1; }

rt="$src/runtime/out/arm64-v8a/assets/runtime"
mkdir -p "$rt" "$src/app/assets/companion"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
unzip -q -o "$apk" 'assets/runtime/manifest.json' 'assets/runtime/licenses/*' \
  'assets/flutter_assets/assets/companion/whale-girl.zip' -d "$tmp"
cp "$tmp/assets/runtime/manifest.json" "$rt/manifest.json"
rm -rf "$rt/licenses"
cp -r "$tmp/assets/runtime/licenses" "$rt/licenses"
cp "$tmp/assets/flutter_assets/assets/companion/whale-girl.zip" "$src/app/assets/companion/whale-girl.zip"
echo "prepare: updateRepo=$repo; runtime manifest + companion pack taken from $(basename "$apk")"

slim_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [[ -d "$slim_dir/overlay" ]]; then
  cp -a "$slim_dir/overlay/." "$src/"
  echo "prepare: copied overlay files"
fi

if [[ -d "$slim_dir/patches" ]]; then
  for p in "$slim_dir/patches"/*.patch; do
    [[ -e "$p" ]] || continue
    echo "prepare: applying $(basename "$p")"
    if git -C "$src" rev-parse --git-dir >/dev/null 2>&1; then
      git -C "$src" apply --check "$p"
      git -C "$src" apply "$p"
    else
      patch -d "$src" -p1 --dry-run < "$p"
      patch -d "$src" -p1 < "$p"
    fi
  done
fi
