#!/bin/bash
# Builds Ibid.app from these sources. Needs Xcode (or the Command Line Tools) on macOS 15 or later.
#   bash build-app.sh            → build/Ibid.app
#   bash build-app.sh --install  → also copies it to /Applications
set -euo pipefail
cd "$(dirname "$0")"
echo "Compiling (the first build takes a minute or two)…"
if ! swift build -c release; then
  echo; echo "The build failed. Copy the error lines above (the ones with 'error:') and paste them to Claude."; exit 1
fi
BIN="$(swift build -c release --show-bin-path)/Ibid"

APP=build/Ibid.app
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Ibid"
cp Info.plist "$APP/Contents/Info.plist"

# The icon (made from the logo, set in EB Garamond).
cp Resources/Ibid.icns "$APP/Contents/Resources/Ibid.icns"
# EB Garamond, for the app icon's serif wordmark (registered for the app alone at launch).
cp Resources/EBGaramond_500Medium.ttf "$APP/Contents/Resources/"

codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true
echo "Built $APP"

# A disk image to keep, install from, or copy to another Mac: drag Ibid. onto Applications.
VER="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Info.plist)"
DMG="build/Ibid-$VER.dmg"
STAGE="$(mktemp -d)"
cp -R "$APP" "$STAGE/" && ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
# hdiutil sometimes answers "Resource busy" on a busy machine: try up to three times.
for try in 1 2 3; do
  hdiutil create -volname "Ibid. $VER" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null && break
  [ "$try" = 3 ] && { echo "Couldn't make the disk image." >&2; exit 1; }
  sleep 10
done
echo "Disk image: $(cd build && pwd)/Ibid-$VER.dmg"
rm -rf "$STAGE"
cp "$DMG" ~/Downloads/ 2>/dev/null && echo "Copied to ~/Downloads/Ibid-$VER.dmg"
if [ "${1:-}" = "--install" ]; then
  rm -rf /Applications/Ibid.app && cp -R "$APP" /Applications/ && touch /Applications/Ibid.app && echo "Installed: /Applications/Ibid.app"
  # Make Finder and the Dock pick up the new icon.
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/Ibid.app >/dev/null 2>&1 || true
fi
