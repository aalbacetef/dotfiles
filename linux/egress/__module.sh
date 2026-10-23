#!/usr/bin/bash
#
# egress module — install the `eu-egress` launcher and its single config
# file, then regenerate the "(*EU)" desktop entries.
#
# The launcher routes a selected app's traffic through the Amsterdam
# egress proxy on the VPN droplet (infrastructure-2.0, resources/vpn,
# role egress-proxy). See config.toml for the app list.

set -euo pipefail

current_dir="$(dirname "$(realpath "${BASH_SOURCE[0]}")")"
bin_dir="$HOME/.local/bin"
bin_path="$bin_dir/eu-egress"
config_dir="$HOME/.config/eu-egress"
config_path="$config_dir/config.toml"

log() {
  now="$(date +"%H:%M:%S")"
  echo "[egress | $now]" "$@"
}

link_file() {
  local src="$1"
  local dst="$2"

  if test -L "$dst" && test "$(readlink "$dst")" = "$src"; then
    log "already linked: $dst"
    return 0
  fi

  if test -e "$dst" && ! test -L "$dst"; then
    log "refusing to overwrite a regular file: $dst"
    return 1
  fi

  log "linking $src -> $dst"
  ln -sfn "$src" "$dst"
}

if ! command -v bun >/dev/null 2>&1; then
  log "bun not found on PATH; install it first (nix profile install)"
  exit 1
fi

mkdir -p "$bin_dir" "$config_dir"

chmod +x "$current_dir/egress.ts"
link_file "$current_dir/egress.ts" "$bin_path"
link_file "$current_dir/config.toml" "$config_path"

log "syncing desktop entries"
"$bin_path" sync

log "done. launch the \"(EU)\" app entry, or run: eu-egress status"
