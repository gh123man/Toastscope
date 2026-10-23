#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BUILD="$ROOT/ThermalProbe/.dist/metalfx-tests"
mkdir -p "$BUILD"
xcrun swiftc -O -module-cache-path "$BUILD/module-cache" \
  "$ROOT/ThermalProbe/App/Sources/TemporalPreviewUpscaler.swift" \
  "$ROOT/ThermalProbe/App/Sources/PreviewEnhancer.swift" \
  "$ROOT/ThermalProbe/Tests/MetalFX/main.swift" -o "$BUILD/metalfx-tests"
MTL_DEBUG_LAYER=1 "$BUILD/metalfx-tests"
