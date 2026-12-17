#!/bin/bash
# Builds "Dante Meter Bridge.app" and installs it in /Applications.
#
#   mac/build.sh             build and install
#   mac/build.sh --no-install   build only, into mac/build/
#
# Needs Xcode (or its Command Line Tools) and Node.js. The app is for this
# Mac's processor and is signed for local use only, not for distribution.
set -euo pipefail

cd "$(dirname "$0")/.."
NAME="Dante Meter Bridge"
BUNDLE_ID="local.dante-meter-bridge"
BUILD="mac/build"
APP="$BUILD/$NAME.app"
DEST="/Applications/$NAME.app"

INSTALL=1
case "${1:-}" in
  "") ;;
  --no-install) INSTALL=0 ;;
  *) echo "Usage: mac/build.sh [--no-install]" >&2; exit 2 ;;
esac

command -v node >/dev/null || { echo "Node.js is not installed." >&2; exit 1; }
xcrun --find swiftc >/dev/null 2>&1 || { echo "Swift is not installed. Run: xcode-select --install" >&2; exit 1; }

NODE="$(node -p process.execPath)"
VERSION="$(node -p 'require("./package.json").version')"
# Homebrew's Node can depend on libraries outside the app; nodejs.org's does not.
if otool -L "$NODE" | tail -n +2 | grep -qvE '^[[:space:]]+(/usr/lib|/System)/'; then
  echo "$NODE needs other installed libraries, so it can't be bundled." >&2
  echo "Put a Node.js from https://nodejs.org first in your PATH and try again." >&2
  exit 1
fi

echo "Building $NAME $VERSION with Node.js $(node -v)..."
rm -rf "$BUILD"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources/bridge" "$BUILD/icon.iconset"

xcrun swiftc -O -target "$(uname -m)-apple-macosx13.0" mac/main.swift -o "$APP/Contents/MacOS/$NAME"
cp "$NODE" "$APP/Contents/Helpers/node"
cp mac/parent-watch.js "$APP/Contents/Resources/"
cp -R server.js lib public package.json LICENSE "$APP/Contents/Resources/bridge/"

xcrun swiftc mac/make-icon.swift -o "$BUILD/make-icon"
"$BUILD/make-icon" "$BUILD/icon.png"
for s in 16 32 128 256 512; do
  sips -z $s $s "$BUILD/icon.png" --out "$BUILD/icon.iconset/icon_${s}x${s}.png" >/dev/null
  sips -z $((s * 2)) $((s * 2)) "$BUILD/icon.png" --out "$BUILD/icon.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$BUILD/icon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>$NAME</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.music</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSLocalNetworkUsageDescription</key><string>Finds Dante devices on your network and shows their audio levels.</string>
</dict>
</plist>
EOF
plutil -lint -s "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"

if [ "$INSTALL" = 0 ]; then
  echo "Built: $PWD/$APP"
  exit 0
fi

if pgrep -f "^$DEST/Contents/MacOS/" >/dev/null; then
  echo "$NAME is open. Quit it, then run this again." >&2
  exit 1
fi
if [ -e "$DEST" ]; then
  if [ "$(defaults read "$DEST/Contents/Info" CFBundleIdentifier 2>/dev/null)" != "$BUNDLE_ID" ]; then
    echo "$DEST is a different app, so it was left alone." >&2
    exit 1
  fi
  rm -rf "$DEST"
fi
ditto "$APP" "$DEST"
rm -rf "$BUILD" # a second copy would show up in Spotlight
echo "Installed: $DEST"
