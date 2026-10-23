#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"
case "${1:---help}" in
  --capture|--bridge)
    mode="$1"; shift
    mkdir -p research/.build research/evidence
    swiftc -module-cache-path research/.build/module-cache research/tools/capture_probe.swift -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker research/tools/capture-info.plist -o research/.build/capture_probe
    if [[ "$mode" == --capture ]]; then exec research/.build/capture_probe "$ROOT/research/evidence/frame.yuyv"; fi
    exec python3 bridge/serve.py "$@"
    ;;
  --build-ios)
    shift
    ThermalProbe/scripts/generate_xcodeproj.sh
    exec xcodebuild -project ThermalProbe/ThermalProbe.xcodeproj -scheme ThermalProbe -destination 'generic/platform=iOS' -derivedDataPath ThermalProbe/.dist/DerivedData CODE_SIGNING_ALLOWED=NO "$@" build
    ;;
  --test-ui)
    shift
    ThermalProbe/scripts/generate_xcodeproj.sh
    exec xcodebuild -project ThermalProbe/ThermalProbe.xcodeproj -scheme ThermalProbeUI -derivedDataPath ThermalProbe/.dist/UITestDerivedData CODE_SIGNING_ALLOWED=NO test "$@"
    ;;
  --test-metalfx) exec bash ThermalProbe/scripts/test_metalfx.sh ;;
  --test-usb) exec bash ThermalProbe/scripts/test_usb_transport.sh ;;
  --test) exec swift test --package-path ThermalProbe --scratch-path ThermalProbe/.dist/swift-build ;;
  *)
    echo 'Usage: ./run.sh --capture | --bridge [--lan] [--port 8765] | --build-ios | --test | --test-usb | --test-metalfx | --test-ui [xcodebuild options]'
    echo 'iOS build is unsigned and does not install anything. See README.md for device testing.'
    ;;
esac
