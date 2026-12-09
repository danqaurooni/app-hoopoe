#!/bin/bash
# Builds Hodhod.app from these sources. Needs Xcode (or the Command Line Tools) on macOS 15 or later.
#   bash build-app.sh            → build/Hodhod.app
#   bash build-app.sh --install  → also copies it to /Applications
set -euo pipefail
cd "$(dirname "$0")"
echo "Compiling (the first build takes a minute or two)…"
if ! swift build -c release; then
  echo; echo "The build failed. Copy the error lines above (the ones with 'error:') and paste them to Claude."; exit 1
fi
BIN="$(swift build -c release --show-bin-path)/Hodhod"

APP=build/Hodhod.app
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Hodhod"
cp Info.plist "$APP/Contents/Info.plist"

# The icon: the hoopoe's head (from the iconset mac/art/render.py makes); both drawings, with and without split tips,
# for the choices in Settings → Appearance; and the layers the opener and the corner crest move.
iconutil -c icns Resources/Hodhod.iconset -o "$APP/Contents/Resources/Hodhod.icns"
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
    hdiutil create -volname "Hodhod $VER" -srcfolder "$stage" -ov -format UDZO "$2" >/dev/null && break
    [ "$try" = 3 ] && { echo "Couldn't make the disk image." >&2; exit 1; }
    sleep 10
  done
  rm -rf "$stage"
}
# A disk image to keep, install from, or copy to another Mac: drag Hodhod onto Applications.
make_dmg Hodhod.app "build/Hodhod-$VER.dmg"
echo "Disk image: $(cd build && pwd)/Hodhod-$VER.dmg"
# The bridge from the app's first name: an updater from before the rename (Ibid. 0.26 and earlier) looks for
# Ibid-<version>.dmg holding Ibid.app. The same app, under that name, so it can install it; the new updater then
# moves it to Hodhod.app. Drop once no Mac runs a version before 0.27.
make_dmg Ibid.app "build/Ibid-$VER.dmg"
cp "build/Hodhod-$VER.dmg" ~/Downloads/ 2>/dev/null && echo "Copied to ~/Downloads/Hodhod-$VER.dmg"
if [ "${1:-}" = "--install" ]; then
  rm -rf /Applications/Hodhod.app /Applications/Ibid.app && cp -R "$APP" /Applications/ && touch /Applications/Hodhod.app && echo "Installed: /Applications/Hodhod.app"
  # Make Finder and the Dock pick up the new icon.
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/Hodhod.app >/dev/null 2>&1 || true
fi
