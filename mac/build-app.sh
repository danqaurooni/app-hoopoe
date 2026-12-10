#!/bin/bash
# Builds Hoopoe.app from these sources. Needs Xcode (or the Command Line Tools) on macOS 15 or later.
#   bash build-app.sh            → build/Hoopoe.app
#   bash build-app.sh --install  → also copies it to /Applications
set -euo pipefail
cd "$(dirname "$0")"
echo "Compiling (the first build takes a minute or two)…"
if ! swift build -c release; then
  echo; echo "The build failed. Copy the error lines above (the ones with 'error:') and paste them to Claude."; exit 1
fi
BIN="$(swift build -c release --show-bin-path)/Hoopoe"

APP=build/Hoopoe.app
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Hoopoe"
cp Info.plist "$APP/Contents/Info.plist"

# The icon: the hoopoe's head (from the iconset mac/art/render.py makes); both drawings, with and without split tips,
# for the choices in Settings → Appearance; and the layers the opener and the corner crest move.
iconutil -c icns Resources/Hoopoe.iconset -o "$APP/Contents/Resources/Hoopoe.icns"
cp -R Resources/Icons Resources/Layers "$APP/Contents/Resources/"
mkdir -p "$APP/Contents/Resources/Sounds" && cp Resources/Sounds/*.wav "$APP/Contents/Resources/Sounds/"

codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true
echo "Built $APP"

VER="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Info.plist)"
# hdiutil sometimes answers "Resource busy" on a busy machine: try up to three times.
make_dmg() {   # make_dmg <folder name for the app> <disk image>
  local stage; stage="$(mktemp -d)"
  cp -R "$APP" "$stage/$1" && ln -s /Applications "$stage/Applications"
  rm -f "$2"
  for try in 1 2 3; do
    hdiutil create -volname "Hoopoe $VER" -srcfolder "$stage" -ov -format UDZO "$2" >/dev/null && break
    [ "$try" = 3 ] && { echo "Couldn't make the disk image." >&2; exit 1; }
    sleep 10
  done
  rm -rf "$stage"
}
# A disk image to keep, install from, or copy to another Mac: drag Hoopoe onto Applications.
make_dmg Hoopoe.app "build/Hoopoe-$VER.dmg"
echo "Disk image: $(cd build && pwd)/Hoopoe-$VER.dmg"
# The bridges from the app's earlier names: an updater from Hodhod (0.28–0.32) looks for Hodhod-<version>.dmg holding
# Hodhod.app, one from Ibid. (0.26 and earlier) for Ibid-<version>.dmg holding Ibid.app. The same app under those
# names, so they can install it; it then moves itself to Hoopoe.app. Drop once no Mac runs an earlier version.
make_dmg Hodhod.app "build/Hodhod-$VER.dmg"
make_dmg Ibid.app "build/Ibid-$VER.dmg"
cp "build/Hoopoe-$VER.dmg" ~/Downloads/ 2>/dev/null && echo "Copied to ~/Downloads/Hoopoe-$VER.dmg"
if [ "${1:-}" = "--install" ]; then
  rm -rf /Applications/Hoopoe.app /Applications/Hodhod.app /Applications/Ibid.app && cp -R "$APP" /Applications/ && touch /Applications/Hoopoe.app && echo "Installed: /Applications/Hoopoe.app"
  # Make Finder and the Dock pick up the new icon.
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/Hoopoe.app >/dev/null 2>&1 || true
fi
