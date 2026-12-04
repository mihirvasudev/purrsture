#!/bin/zsh
# Builds the Purrsture download: Developer ID signed, notarized, stapled, in a .dmg.
# Usage: scripts/release.sh            (from the repo root, Xcode signed in to the team in project.yml)
#        scripts/release.sh --resume   waits for an already-uploaded archive and makes the .dmg
# Output: build/release.noindex/Purrsture-<version>.dmg
set -euo pipefail
RESUME=${1:-}
cd "$(dirname "$0")/.."

OUT=build/release.noindex
ARCHIVE=$OUT/Purrsture.xcarchive
EXPORT=$OUT/export
mkdir -p $OUT
if [[ "$RESUME" != "--resume" ]]; then
  rm -rf $ARCHIVE $EXPORT
  xcodegen generate >/dev/null
  echo "▸ Archiving"
  xcodebuild -project Purrsture.xcodeproj -scheme Purrsture -configuration Release \
    -destination 'generic/platform=macOS' -archivePath $ARCHIVE -allowProvisioningUpdates archive -quiet
  TEAM=$(grep -m1 DEVELOPMENT_TEAM project.yml | awk '{print $2}')
  cat > $OUT/ExportOptions.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>developer-id</string>
  <key>teamID</key><string>$TEAM</string>
  <key>signingStyle</key><string>automatic</string>
  <key>destination</key><string>upload</string>
</dict></plist>
PLIST
  echo "▸ Uploading to Apple for notarization"
  xcodebuild -exportArchive -archivePath $ARCHIVE -exportPath $EXPORT \
    -exportOptionsPlist $OUT/ExportOptions.plist -allowProvisioningUpdates
fi

echo "▸ Waiting for notarization"
for i in {1..360}; do
  if xcodebuild -exportNotarizedApp -archivePath $ARCHIVE -exportPath $EXPORT &>/dev/null; then break; fi
  sleep 20
done
APP="$EXPORT/Purrsture.app"
[[ -d "$APP" ]] || { echo "Notarization didn't finish; rerun: scripts/release.sh --resume"; exit 1; }
xcrun stapler validate "$APP"

VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")
DMG=$OUT/Purrsture-$VERSION.dmg
STAGE=$OUT/dmg
rm -rf $STAGE $DMG
mkdir -p $STAGE
cp -R "$APP" $STAGE/
ln -s /Applications $STAGE/Applications
hdiutil create -volname "Purrsture" -srcfolder $STAGE -ov -format UDZO $DMG >/dev/null
rm -rf $STAGE

echo "▸ Checking"
spctl -a -vvv -t exec "$APP"
codesign -dv --verbose=2 "$APP" 2>&1 | grep -E "Authority=Developer ID|TeamIdentifier|Runtime"
codesign -d --entitlements - "$APP" 2>&1 | grep -E "\[Key\]"
shasum -a 256 $DMG
echo "✓ $DMG"
