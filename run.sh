#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"
case "${1:---help}" in
  --capture|--capture-burst|--bridge)
    mode="$1"; shift
    if [[ "$mode" == --capture-burst ]]; then
      if [[ "$#" != 1 && "$#" != 3 ]] || [[ "$#" == 3 && "$2" != --frames ]]; then
        echo "Usage: ./run.sh --capture-burst NEW_DIRECTORY [--frames COUNT]"; exit 2
      fi
    fi
    mkdir -p research/.build research/evidence
    swiftc -module-cache-path research/.build/module-cache research/tools/capture_probe.swift -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker research/tools/capture-info.plist -o research/.build/capture_probe
    if [[ "$mode" == --capture-burst ]]; then exec research/.build/capture_probe "$ROOT/research/evidence/frame.yuyv" --burst-directory "$@"; fi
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
  --test-burst)
    shift
    if [[ "$#" != 1 ]]; then echo 'Usage: ./run.sh --test-burst NEW_OUTPUT_DIRECTORY'; exit 2; fi
    bash ThermalProbe/scripts/burst_prototype.sh --synthetic --output "$1"
    exec python3 ThermalProbe/Prototype/Burst/test_io.py \
      ThermalProbe/.dist/burst-prototype/burst-prototype \
      "$1/slanted_edge/input-burst" "$1/slanted_edge/burst-celsius.f32le"
    ;;
  --burst-prototype) shift; exec bash ThermalProbe/scripts/burst_prototype.sh "$@" ;;
  --test-metalfx) exec bash ThermalProbe/scripts/test_metalfx.sh ;;
  --test-usb) exec bash ThermalProbe/scripts/test_usb_transport.sh ;;
  --test) shift; exec swift test --package-path ThermalProbe --scratch-path ThermalProbe/.dist/swift-build "$@" ;;
  *)
    echo 'Usage: ./run.sh --capture | --capture-burst NEW_DIRECTORY [--frames COUNT] | --bridge [--lan] [--port 8765] | --build-ios | --test | --test-usb | --test-metalfx | --test-burst NEW_OUTPUT_DIRECTORY | --burst-prototype [options] | --test-ui [xcodebuild options]'
    echo 'iOS build is unsigned and does not install anything. See README.md for device testing.'
    ;;
esac
