#!/usr/bin/env bash

current_dir="$(dirname "$(realpath "${BASH_SOURCE[0]}")")"
cfg_dir="$(realpath ~/.config/nushell)"

log() {
  now=$(date +"%H:%M:%S")
  echo "[nu | $now]" "$@"
}

ensure_cfg_dir() {
  if test ! -d "$cfg_dir"; then
    log "creating $cfg_dir"
    mkdir -p "$cfg_dir"
  fi
}

link_file() {
  local src="$1"
  local dst="$2"

  if test -L "$dst"; then
    log "removing existing symlink: $dst"
    rm "$dst"
  elif test -f "$dst"; then
    log "backing up existing file: $dst -> ${dst}.bak"
    mv "$dst" "${dst}.bak"
  fi

  log "linking $src -> $dst"
  ln -s "$src" "$dst"
}

ensure_cfg_dir
link_file "$current_dir/config.nu" "$cfg_dir/config.nu"
link_file "$current_dir/env.nu" "$cfg_dir/env.nu"

log "done"
