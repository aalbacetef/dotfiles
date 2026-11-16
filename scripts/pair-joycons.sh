#!/usr/bin/bash
# Pair detached Joy-Cons with this machine.
#
# A Joy-Con only searches for hosts it already knows. Pressing a normal button
# makes it look for the Switch, fail, and power off after ~30 s. To pair it
# here it must be in Bluetooth pairing mode: hold the small round SYNC button
# on the rail (between SL and SR) until the four LEDs start chasing.
#
# Usage:
#   ./pair-joycons.sh          # scan 60 s, pair/trust/connect anything found
#   ./pair-joycons.sh 90       # longer scan
#
# Run it, then put each Joy-Con into pairing mode while it scans. Pair them one
# at a time; two simultaneous pairings on one adapter often fail.

set -uo pipefail

scan_seconds=${1:-60}

command -v bluetoothctl >/dev/null || { echo "bluetoothctl not found" >&2; exit 1; }
systemctl is-active --quiet bluetooth || { echo "bluetooth.service is not running" >&2; exit 1; }

echo "scanning for ${scan_seconds}s — hold the SYNC button on each Joy-Con now"
declare -A paired=()

timeout --signal=INT "${scan_seconds}" bluetoothctl scan on 2>/dev/null |
  while IFS= read -r line; do
    [[ $line =~ Device\ ([0-9A-F:]{17})\ (.+)$ ]] || continue
    mac=${BASH_REMATCH[1]}
    name=${BASH_REMATCH[2]}
    [[ $name == *Joy-Con* ]] || continue
    [[ -n ${paired[$mac]:-} ]] && continue
    paired[$mac]=1

    echo
    echo "found: $name ($mac)"
    bluetoothctl trust "$mac" >/dev/null 2>&1
    pair_out=$(bluetoothctl pair "$mac" 2>&1 | tail -1)
    echo "  pair:    ${pair_out}"
    # BlueZ sometimes reports success on the second attempt only.
    if [[ $pair_out != *"successful"* ]]; then
      sleep 1
      echo "  retry:   $(bluetoothctl pair "$mac" 2>&1 | tail -1)"
    fi
    echo "  connect: $(bluetoothctl connect "$mac" 2>&1 | tail -1)"
  done

bluetoothctl scan off >/dev/null 2>&1

echo
echo "known Nintendo devices now:"
bluetoothctl devices 2>/dev/null | grep -i "joy-con\|pro controller" || echo "  (none)"

if systemctl is-active --quiet joycond; then
  echo
  echo "joycond is running; when both halves are connected, press one trigger on each"
  echo "at the same time to publish the combined pad."
fi
