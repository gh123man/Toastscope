#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
OUT="$ROOT/research/evidence/iphone-usb-$(date +%Y%m%d-%H%M%S).logarchive"
mkdir -p "$ROOT/research/evidence"
# Apple's collector requires local administrator authentication. Collect only
# our probe and USB-related messages, and keep the archive out of source control.
sudo /usr/bin/log collect --device --last 30m --output "$OUT" \
  --predicate 'eventMessage CONTAINS "ThermalProbe" OR eventMessage CONTAINS "IOUSBHost" OR eventMessage CONTAINS "AppleUSBHost" OR eventMessage CONTAINS "IOUC "'
printf 'Saved local USB diagnostic archive: %s\n' "$OUT"
