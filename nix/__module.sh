#!/usr/bin/env bash

# Nix reads its user configuration from the whole directory ~/.config/nix, and
# this repo already owns that directory: ~/.config/nix is a symlink to
# nix/config/nix. This module only guarantees that link exists and points here,
# and backs up a real directory if one ever replaces it.
#
# The daemon side (proxy environment) is separate and needs root:
# see linux/nix-daemon/ and `make nix-daemon`.

current_dir="$(dirname "$(realpath "${BASH_SOURCE[0]}")")"
SRC_DIR="$(realpath "$current_dir/config/nix")"
TARGET="$(realpath ~)/.config/nix"

log() {
  now=$(date +"%H:%M:%S")
  echo "[nix | $now]" "$@"
}

needs_install() {
  log "checking $TARGET..."

  if test -L "$TARGET"; then
    if test "$(readlink -f "$TARGET")" = "$SRC_DIR"; then
      log "already linked to $SRC_DIR, nothing to do"
      return 1
    fi
    log "linked somewhere else, relinking"
    return 0
  fi

  if test -d "$TARGET"; then
    log "found a real directory, backing it up to $TARGET.backup"
    mv "$TARGET" "$TARGET.backup"
  fi

  return 0
}

install() {
  log "ln -sfn $SRC_DIR $TARGET"
  ln -sfn "$SRC_DIR" "$TARGET"
}

if needs_install; then
  install
fi
