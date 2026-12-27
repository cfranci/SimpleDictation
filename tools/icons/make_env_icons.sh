#!/bin/bash
# Regenerates design/env-icons/AppIcon-{DEV,TEST}.icns from the production icon_1024.png.
# Run after changing the production icon. Needs Xcode command line tools (swift, sips, iconutil).
set -euo pipefail
cd "$(dirname "$0")/../.."
OUT=design/env-icons; mkdir -p "$OUT"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
make_one() {  # name label hex
  local png="$T/$1.png" set="$T/$1.iconset"; mkdir -p "$set"
  swift tools/icons/make_env_icon.swift icon_1024.png "$2" "$3" "$png"
  for s in 16 32 128 256 512; do
    sips -z $s $s "$png" --out "$set/icon_${s}x${s}.png" >/dev/null
    sips -z $((s*2)) $((s*2)) "$png" --out "$set/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$set" -o "$OUT/AppIcon-$1.icns"
}
make_one DEV  DEV  FF9500   # orange
make_one TEST TEST AF52DE   # purple
echo "wrote $OUT/AppIcon-DEV.icns and $OUT/AppIcon-TEST.icns"
