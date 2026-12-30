#!/bin/bash
# Removes the app and its permissions. What it remembered stays in ~/Library/Application Support/Launcher.
set -euo pipefail
cd "$(dirname "$0")"
source ./installed-app.sh
stop_app
tccutil reset All com.pislop.launcher >/dev/null 2>&1 || true
rm -rf "$DEST"
echo "Removed. If you turned on Open at login, also check System Settings > General > Login Items."
