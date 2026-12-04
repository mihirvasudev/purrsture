#!/bin/zsh
# Builds Purrsture.app from Sources/*.swift and Resources/ (needs Xcode or the Command Line Tools; no downloads).
# Usage: ./build.sh            build only
#        ./build.sh --open     build (if needed) and launch
#        ./build.sh --install  build and copy to ~/Applications
set -euo pipefail
cd "${0:A:h}"
APP=Purrsture.app
BIN=$APP/Contents/MacOS/Purrsture

stale=0
[[ -x $BIN ]] || stale=1
for f in Sources/*.swift build.sh Resources/**/*(.N); do [[ $f -nt $BIN ]] && stale=1; done

if (( stale )); then
  echo "Building $APP…"
  rm -rf $APP
  mkdir -p $APP/Contents/MacOS $APP/Contents/Resources
  swiftc -O -swift-version 5 -target arm64-apple-macos14.0 Sources/*.swift -o $BIN
  cp -R Resources/cat Resources/voice Resources/AppIcon.icns $APP/Contents/Resources/
  cat > $APP/Contents/Info.plist <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>local.purrsture</string>
  <key>CFBundleName</key><string>Purrsture</string>
  <key>CFBundleDisplayName</key><string>Purrsture</string>
  <key>CFBundleExecutable</key><string>Purrsture</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>2.0</string>
  <key>CFBundleVersion</key><string>2</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSCameraUsageDescription</key><string>Purrsture looks at a few camera frames per second to check your posture. Frames are analysed on this Mac and never saved or sent anywhere.</string>
</dict></plist>
PLIST
  # App Sandbox with camera only: no network entitlement, so macOS itself blocks any network access.
  codesign --force --sign - --entitlements Purrsture.entitlements $APP
  echo "Built $APP"
fi

case "${1:-}" in
  --open) open $APP ;;
  --install) rm -rf ~/Applications/$APP; mkdir -p ~/Applications; cp -R $APP ~/Applications/ && echo "Installed to ~/Applications/$APP" ;;
esac
