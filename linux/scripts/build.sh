#!/bin/bash
# Builds and checks Launcher for Sway, puts it in ~/.local, and sets it to start with Sway. Starts it again if it was running.
# With --no-install it stops after the checks.
set -euo pipefail
cd "$(dirname "$0")/.."
cargo test --release --locked --quiet
cargo build --release --locked
TRY="$(mktemp)"; trap 'rm -f "$TRY"' EXIT
{ echo 'set $mod Mod4'; cat sway.conf; } > "$TRY"
sway --validate -c "$TRY"
[[ "${1:-}" == --no-install ]] && exit
OUT="${CARGO_TARGET_DIR:-target}/release/pislop-launcher"
SHARE="${XDG_DATA_HOME:-$HOME/.local/share}/pislop-launcher"
UNITS="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
install -Dm755 "$OUT" "$HOME/.local/bin/pislop-launcher"
install -Dm644 -t "$SHARE" sway.conf waybar.css
install -Dm644 -t "$UNITS" pislop-launcher.service
systemctl --user daemon-reload
if systemctl --user cat sway-session.target >/dev/null 2>&1; then
  systemctl --user --quiet enable pislop-launcher
  systemctl --user try-restart pislop-launcher
  echo "Installed. It starts with Sway; to start it now: systemctl --user start pislop-launcher"
else
  echo "Installed. There is no sway-session.target here, so add this to your Sway config: exec ~/.local/bin/pislop-launcher"
fi
