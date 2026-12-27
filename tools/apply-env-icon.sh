#!/bin/bash
# Xcode post-build phase (REQ-012). Non-Release builds get a labeled DEV or TEST
# border frame on the app icon; Release (production) keeps the unframed icon.
# Env (set by Xcode): CONFIGURATION, SRCROOT, TARGET_BUILD_DIR, UNLOCALIZED_RESOURCES_FOLDER_PATH.
# Optional: SD_BUILD_ENV=TEST selects the TEST frame (default DEV).
set -euo pipefail
ICON="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/AppIcon.icns"
DIR="$SRCROOT/design/env-icons"

if [ "$CONFIGURATION" = "Release" ]; then
  # Fail-safe: a production bundle must never carry a DEV/TEST frame.
  for e in DEV TEST; do
    if [ -f "$ICON" ] && cmp -s "$ICON" "$DIR/AppIcon-$e.icns"; then
      echo "error: Release bundle has the $e icon frame" >&2; exit 1
    fi
  done
  echo "Release: production icon, no frame"; exit 0
fi

ENVNAME="${SD_BUILD_ENV:-DEV}"
case "$ENVNAME" in DEV|TEST) ;; *) echo "error: SD_BUILD_ENV must be DEV or TEST, got '$ENVNAME'" >&2; exit 1;; esac
[ -f "$DIR/AppIcon-$ENVNAME.icns" ] || { echo "error: missing $DIR/AppIcon-$ENVNAME.icns (run tools/icons/make_env_icons.sh)" >&2; exit 1; }
cp "$DIR/AppIcon-$ENVNAME.icns" "$ICON"
echo "$CONFIGURATION: applied $ENVNAME icon frame"
