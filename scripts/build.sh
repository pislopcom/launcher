#!/bin/bash
# Builds and checks the app. Then moves it to ~/Applications, and starts it on first install or if it was running.
# With --no-install it stops after the checks and leaves build/Launcher.app: delete that when done.
# Needs only the Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/installed-app.sh
if [[ "${1:-}" != --no-install ]]; then check_app; fi
APP=build/Launcher.app
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -whole-module-optimization -swift-version 5 -target "$(uname -m)-apple-macos14.0" Sources/*.swift -lsqlite3 -o "$APP/Contents/MacOS/Launcher"
rm -rf build/AppIcon.iconset
"$APP/Contents/MacOS/Launcher" --render-app-icon build/AppIcon.iconset
iconutil -c icns -o "$APP/Contents/Resources/AppIcon.icns" build/AppIcon.iconset
cat > "$APP/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.pislop.launcher</string>
<key>CFBundleName</key><string>Launcher</string>
<key>CFBundleExecutable</key><string>Launcher</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSAppleEventsUsageDescription</key><string>To list and switch browser tabs, and to run the system commands you choose.</string>
<key>NSDesktopFolderUsageDescription</key><string>To find folders and files by name.</string>
<key>NSDocumentsFolderUsageDescription</key><string>To find folders and files by name.</string>
<key>NSDownloadsFolderUsageDescription</key><string>To find folders and files by name.</string>
</dict></plist>
P
# With the certificate of make-certificate.sh, if it is there, macOS takes a new build for the same app. "-" is a signature without one.
ID="$(security find-identity -p codesigning | sed -n 's/^ *[0-9]*) \([0-9A-F]*\) "Launcher Local Signing".*/\1/p' | head -1)"
codesign --force --sign "${ID:--}" "$APP"
"$APP/Contents/MacOS/Launcher" --check
[[ "${1:-}" == --no-install ]] && exit 0

stop_app
# macOS gives permissions to whatever meets this requirement: the certificate, or without one this exact build.
# If it changed, the old permissions would look switched on in System Settings and do nothing.
requirement() { codesign -d -r- "$1" 2>/dev/null | sed -n 's/.*designated => //p'; }
if [[ -d "$DEST" && "$(requirement "$DEST")" != "$(requirement "$APP")" ]]; then
  tccutil reset All com.pislop.launcher >/dev/null 2>&1 || true
  echo "The signature is different: allow Accessibility and your browsers again in Launcher's settings."
fi
mkdir -p "$HOME/Applications"
# Moved, not copied: with a second copy in build/, macOS can open that one at login, next to the installed one.
rm -rf "$DEST"; mv "$APP" "$DEST"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
"$LSREGISTER" -u "$PWD/$APP" >/dev/null 2>&1 || true
"$LSREGISTER" -f "$DEST"
if [[ $START != no ]]; then open "$DEST"; fi
echo "Installed $DEST"
