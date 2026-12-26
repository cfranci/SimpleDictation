#!/bin/bash
# Build + Developer-ID sign + notarize + staple + DMG, for distributing to anyone.
# Prereqs (one-time):
#   1. A "Developer ID Application" certificate in your keychain
#      (Xcode > Settings > Accounts > Manage Certificates > + > Developer ID Application).
#   2. A notarytool keychain profile with your Apple ID + app-specific password:
#      xcrun notarytool store-credentials SD-notary \
#        --apple-id YOU@EXAMPLE.COM --team-id <TEAMID> --password <app-specific-password>
# Usage: ./notarize-dmg.sh [profile-name]   (default profile: SD-notary)
set -e
set -o pipefail
cd "$(dirname "$0")"

APP="SimpleDictation"
PROFILE="${1:-SD-notary}"
VERSION=$(grep 'MARKETING_VERSION:' project.yml | head -1 | awk '{print $2}' | tr -d '"')
ENTITLEMENTS="SimpleDictation-dist.entitlements"

# --- find the Developer ID Application identity ---
DEVID=$(security find-identity -v -p codesigning | grep "Developer ID Application" | head -1 | sed -E 's/.*"([^"]+)".*/\1/')
if [ -z "$DEVID" ]; then
  echo "ERROR: no 'Developer ID Application' certificate in the keychain."
  echo "Create one: Xcode > Settings > Accounts > Manage Certificates > + > Developer ID Application."
  exit 1
fi
echo "==> Signing identity: $DEVID"

# --- build Release ---
echo "==> Building ${APP} v${VERSION} (Release)..."
xcodegen generate >/dev/null
xcodebuild -project ${APP}.xcodeproj -scheme ${APP} -configuration Release -derivedDataPath build build 2>&1 | tail -3
APPPATH="build/Build/Products/Release/${APP}.app"

# --- sign nested code bottom-up, then the app (hardened runtime + secure timestamp) ---
echo "==> Signing nested frameworks/dylibs..."
if [ -d "$APPPATH/Contents/Frameworks" ]; then
  find "$APPPATH/Contents/Frameworks" -type f -name "*.dylib" -print0 | while IFS= read -r -d '' f; do
    codesign --force --timestamp --options runtime -s "$DEVID" "$f"
  done
  find "$APPPATH/Contents/Frameworks" -maxdepth 1 -name "*.framework" -print0 | while IFS= read -r -d '' fw; do
    codesign --force --timestamp --options runtime -s "$DEVID" "$fw"
  done
fi
echo "==> Signing the app bundle..."
codesign --force --timestamp --options runtime --entitlements "$ENTITLEMENTS" -s "$DEVID" "$APPPATH"
echo "==> Verifying signature..."
codesign --verify --deep --strict --verbose=2 "$APPPATH"
# Release gate (#17): hardened runtime must be on and library validation must not be disabled.
# Must be exactly flags=0x10000(runtime) per `codesign -dv --verbose=4`, checked BEFORE notarization.
CSINFO=$(codesign -dv --verbose=4 "$APPPATH" 2>&1)
echo "$CSINFO" | grep -qF "flags=0x10000(runtime)" || { echo "ERROR: expected flags=0x10000(runtime), got: $(echo "$CSINFO" | grep -E '^CodeDirectory' )"; exit 1; }
if codesign -d --entitlements - "$APPPATH" 2>/dev/null | grep -q "disable-library-validation"; then
  echo "ERROR: disable-library-validation is set on the release build"; exit 1
fi
codesign -dv --verbose=4 "$APPPATH" 2>&1 | grep -iE "Authority=|TeamIdentifier|flags" | head -4

# --- build the DMG from the signed app ---
echo "==> Building DMG..."
DMG="${APP}-${VERSION}.dmg"
STAGE=$(mktemp -d)   # private per-run staging dir, not a fixed shared /tmp path (#17)
trap 'rm -rf "$STAGE"' EXIT
cp -R "$APPPATH" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -volname "$APP" -srcfolder "$STAGE" -ov -format UDZO "$DMG"
rm -rf "$STAGE"

# --- sign the DMG itself (the .app inside is already signed) ---
echo "==> Signing DMG..."
codesign --force --timestamp -s "$DEVID" "$DMG"
codesign --verify --verbose=2 "$DMG"

# --- notarize the DMG; Apple also notarizes the .app inside it ---
echo "==> Submitting DMG to Apple notary service (profile: $PROFILE)..."
xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait

# --- staple the ticket onto the DMG, and onto the app for local installs ---
echo "==> Stapling..."
xcrun stapler staple "$DMG"
xcrun stapler validate "$DMG"
xcrun stapler staple "$APPPATH"

echo ""
echo "==> DONE. Notarized + stapled: $DMG ($(du -h "$DMG" | cut -f1))"
echo "==> Gatekeeper check:"
spctl -a -vv -t open --context context:primary-signature "$DMG"
spctl -a -vv "$APPPATH"
