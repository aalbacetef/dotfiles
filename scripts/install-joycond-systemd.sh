#!/usr/bin/bash
# Wire the nix-installed `joycond` into systemd + udev.
#
# `nix profile install` only puts the binary on PATH. On a non-NixOS host
# nothing copies the systemd unit or the udev rules into /etc, so the daemon
# never starts and the Joy-Cons stay invisible to every application. This
# script installs those pieces, deriving everything from the installed
# package so the paths stay correct.
#
# It also writes its own unit instead of copying the packaged one: the
# packaged unit hardcodes a /nix/store path that changes on every upgrade,
# while ~/.nix-profile/bin/joycond is a stable symlink that follows upgrades.
#
# Usage:
#   sudo ./install-joycond-systemd.sh              # install + enable + start
#   sudo ./install-joycond-systemd.sh --uninstall  # remove everything it added
#   sudo ./install-joycond-systemd.sh --check      # report current state
#
# After installing: pair the Joy-Cons (hold the sync button on the rail until
# the LEDs chase), then `bluetoothctl` -> pair/connect each one. joycond turns
# a connected pair into a single virtual "Pro Controller".

set -euo pipefail

UNIT_NAME="joycond.service"
UNIT_PATH="/etc/systemd/system/${UNIT_NAME}"
RULE_NAMES=(72-joycond.rules 89-joycond.rules)
MODULE_CONF="joycond.conf"

die() {
  echo "error: $*" >&2
  exit 1
}

require_root() {
  [[ ${EUID} -eq 0 ]] || die "run this with sudo"
}

# The user who invoked sudo owns the nix profile we care about.
target_user() {
  echo "${SUDO_USER:-${USER}}"
}

joycond_binary() {
  local home
  home=$(getent passwd "$(target_user)" | cut -d: -f6)
  echo "${home}/.nix-profile/bin/joycond"
}

store_root() {
  local bin="$1"
  [[ -x ${bin} ]] || die "no joycond at ${bin}; install it first (nix profile)"
  local resolved
  resolved=$(readlink -f "${bin}")
  dirname "$(dirname "${resolved}")"
}

install_files() {
  local bin store
  bin=$(joycond_binary)
  store=$(store_root "${bin}")

  # udev rules: these tag the raw halves for joycond and deliberately hide the
  # Pro Controller hidraw node from user sessions (Steam would otherwise grab
  # it and joycond could not create a rumble/IMU-capable virtual pad).
  local rule
  for rule in "${RULE_NAMES[@]}"; do
    [[ -f ${store}/etc/udev/rules.d/${rule} ]] ||
      die "missing ${rule} in ${store} (unexpected package layout)"
    install -Dm0644 "${store}/etc/udev/rules.d/${rule}" "/etc/udev/rules.d/${rule}"
    echo "installed /etc/udev/rules.d/${rule}"
  done

  if [[ -f ${store}/lib/modules-load.d/${MODULE_CONF} ]]; then
    install -Dm0644 "${store}/lib/modules-load.d/${MODULE_CONF}" "/etc/modules-load.d/${MODULE_CONF}"
    echo "installed /etc/modules-load.d/${MODULE_CONF}"
  fi

  cat >"${UNIT_PATH}" <<EOF
[Unit]
Description=joycond (Nintendo Switch controller merger)
After=bluetooth.service
Wants=bluetooth.service

[Service]
ExecStart=${bin}
Restart=always
RestartSec=2
User=root

[Install]
WantedBy=multi-user.target
EOF
  echo "wrote ${UNIT_PATH} (ExecStart=${bin})"

  udevadm control --reload-rules
  # Joy-Con rules only act on "add", so replay add for the input subsystem.
  udevadm trigger --action=add --subsystem-match=input
  systemctl daemon-reload
  systemctl enable --now "${UNIT_NAME}"

  modprobe hid_nintendo 2>/dev/null || true
  modprobe ledtrig-timer 2>/dev/null || true
}

uninstall_files() {
  systemctl disable --now "${UNIT_NAME}" 2>/dev/null || true
  rm -f "${UNIT_PATH}"
  local rule
  for rule in "${RULE_NAMES[@]}"; do
    rm -f "/etc/udev/rules.d/${rule}"
  done
  rm -f "/etc/modules-load.d/${MODULE_CONF}"
  udevadm control --reload-rules
  systemctl daemon-reload
  echo "removed joycond unit, udev rules and modules-load entry"
}

check_state() {
  local bin
  bin=$(joycond_binary)
  echo "binary:        ${bin}"
  if [[ -x ${bin} ]]; then
    echo "binary path:   $(readlink -f "${bin}")"
  fi
  echo "unit:          $([[ -f ${UNIT_PATH} ]] && echo present || echo missing)"
  local rule
  for rule in "${RULE_NAMES[@]}"; do
    echo "udev ${rule}: $([[ -f /etc/udev/rules.d/${rule} ]] && echo present || echo missing)"
  done
  echo "service:       $(systemctl is-active "${UNIT_NAME}" 2>/dev/null || true)"
  echo "hid_nintendo:  $(lsmod | grep -q '^hid_nintendo' && echo loaded || echo not-loaded)"
  echo "joycond pid:   $(pgrep -x joycond || echo none)"
}

main() {
  case "${1:---install}" in
  --install) require_root && install_files ;;
  --uninstall) require_root && uninstall_files ;;
  --check) check_state ;;
  *) die "usage: $0 [--install|--uninstall|--check]" ;;
  esac

  if [[ "${1:---install}" == "--install" ]]; then
    echo
    echo "joycond is running. Next:"
    echo "  1. hold the sync button on each Joy-Con rail (LEDs chase)"
    echo "  2. bluetoothctl -> scan on -> pair <MAC> -> connect <MAC>"
    echo "  3. both halves connected => one virtual 'Pro Controller' appears"
    echo "  4. verify with: evtest   (pick the Pro Controller)"
    echo
    echo "Re-run this script after joycond is upgraded if the unit was removed."
  fi
}

main "$@"
