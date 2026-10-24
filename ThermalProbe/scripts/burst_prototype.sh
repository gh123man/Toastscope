#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BUILD="$ROOT/ThermalProbe/.dist/burst-prototype"
mkdir -p "$BUILD"
xcrun swiftc -O -module-cache-path "$BUILD/module-cache" \
  "$ROOT/ThermalProbe/Sources/ThermalProbeCore/ThermalFrame.swift" \
  "$ROOT/ThermalProbe/App/Sources/TemporalPreviewUpscaler.swift" \
  "$ROOT/ThermalProbe/Sources/ThermalBurst/Reconstruction.swift" \
  "$ROOT/ThermalProbe/Sources/ThermalBurst/MetalBurstSolver.swift" \
  "$ROOT/ThermalProbe/Sources/ThermalBurst/LocalBurstReconstructor.swift" \
  "$ROOT/ThermalProbe/Prototype/Burst/Benchmark.swift" \
  "$ROOT/ThermalProbe/Prototype/Burst/LocalBenchmark.swift" \
  "$ROOT/ThermalProbe/Sources/ThermalBurst/HigherResolution.swift" \
  "$ROOT/ThermalProbe/Prototype/Burst/HigherResolutionBenchmark.swift" \
  "$ROOT/ThermalProbe/Prototype/Burst/main.swift" -o "$BUILD/burst-prototype"
exec "$BUILD/burst-prototype" "$@"
