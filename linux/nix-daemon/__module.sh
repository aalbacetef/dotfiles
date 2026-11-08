#!/usr/bin/env bash

# Install the proxy drop-in for nix-daemon. Needs root; the user-level
# ~/.config/nix/nix.conf is handled by `make nix` instead.
#
# Restarting the daemon cancels any build in flight, so refuse while a nix
# client is connected.

current_dir="$(dirname "$(realpath "${BASH_SOURCE[0]}")")"
SRC="$current_dir/nix-daemon.service.d/proxy.conf"
DEST_DIR="/etc/systemd/system/nix-daemon.service.d"
DEST="$DEST_DIR/proxy.conf"

log() {
  now=$(date +"%H:%M:%S")
  echo "[nix-daemon | $now]" "$@"
}

if pgrep -x nix >/dev/null 2>&1; then
  log "a nix client is running; letting it finish first"
  exit 1
fi

if ! sudo -v; then
  log "sudo is required to write $DEST"
  exit 1
fi

sudo install -Dm644 "$SRC" "$DEST"
log "installed $DEST"
sudo systemctl daemon-reload
sudo systemctl restart nix-daemon
log "nix-daemon restarted"
sudo systemctl show nix-daemon -p Environment --value
