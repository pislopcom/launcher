#!/bin/bash
# Removes Launcher for Sway. Take its line out of your Sway config yourself.
set -euo pipefail
systemctl --user disable --now pislop-launcher 2>/dev/null || true
rm -f "$HOME/.local/bin/pislop-launcher" "${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/pislop-launcher.service"
SHARE="${XDG_DATA_HOME:-$HOME/.local/share}/pislop-launcher"
rm -f "$SHARE/sway.conf"
rmdir "$SHARE" 2>/dev/null || true
systemctl --user daemon-reload
echo "Removed."
