#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"
case "${1:---help}" in
  --screenshots)
    shift
    exec python3 ThermalProbe/scripts/screenshots.py "$@"
    ;;
  --capture|--capture-burst)
    mode="$1"; shift
    if [[ "$mode" == --capture-burst && "$#" != 1 ]]; then echo "Usage: ./run.sh --capture-burst NEW_DIRECTORY"; exit 2; fi
    mkdir -p ThermalProbe/.dist/capture research/evidence
    swiftc -module-cache-path ThermalProbe/.dist/capture/module-cache ThermalProbe/Tools/Capture/capture_frames.swift -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker ThermalProbe/Tools/Capture/Info.plist -o ThermalProbe/.dist/capture/capture_probe
    if [[ "$mode" == --capture-burst ]]; then exec ThermalProbe/.dist/capture/capture_probe "$ROOT/research/evidence/frame.yuyv" --burst-directory "$1"; fi
    if [[ "$mode" == --capture ]]; then exec ThermalProbe/.dist/capture/capture_probe "$ROOT/research/evidence/frame.yuyv"; fi
    ;;
  --index-gallery)
    shift
    exec python3 ThermalProbe/Tools/Analysis/index_gallery.py "$@"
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
    echo 'Usage: ./run.sh --index-gallery COPIED_DOCUMENTS NEW_OUTPUT_DIRECTORY | --capture | --capture-burst NEW_DIRECTORY | --build-ios | --test | --test-usb | --test-metalfx | --test-burst NEW_OUTPUT_DIRECTORY | --burst-prototype [options] | --test-ui [xcodebuild options]'
    echo '       ./run.sh --screenshots [--check | --skip-build] [--output DIRECTORY]'
    echo 'iOS build is unsigned and does not install anything. See docs/DEVELOPMENT.md for device testing.'
    ;;
esac
