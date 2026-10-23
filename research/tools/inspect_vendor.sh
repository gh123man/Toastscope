#!/usr/bin/env bash
# Inspect your own officially downloaded iOS app. No decryption or modification.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
APP="${1:-/Applications/Thermal P2.app/Wrapper/ThermalP2.app}"
OUT="$ROOT/research/evidence"
mkdir -p "$OUT"
plutil -extract UISupportedExternalAccessoryProtocols json -o - "$APP/Info.plist"
otool -L "$APP/ThermalP2" > "$OUT/vendor-frameworks.txt"
nm -u "$APP/ThermalP2" > "$OUT/vendor-imports.txt"
otool -ov "$APP/ThermalP2" > "$OUT/vendor-objc.txt"
codesign -d --entitlements - "$APP" > "$OUT/vendor-entitlements.txt" 2> "$OUT/vendor-codesign.txt"
shasum -a 256 "$APP/ThermalP2"
echo "Architecture evidence saved under $OUT"
