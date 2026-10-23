#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Build and launch the app in an iOS Simulator.

Usage:
  run_ios_simulator_app.sh [--configuration debug|release] [--destination <xcodebuild destination>] [--build-only]
USAGE
}

CONFIGURATION="debug"
DESTINATION="platform=iOS Simulator,name=iPhone 16"
BUILD_ONLY=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --configuration)
      CONFIGURATION="${2:-}"
      shift 2
      ;;
    --destination)
      DESTINATION="${2:-}"
      shift 2
      ;;
    --build-only)
      BUILD_ONLY=true
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PACKAGE_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
DERIVED_DATA_PATH="$PACKAGE_DIR/.dist/.derived-data"
XCODE_CONFIGURATION="$(tr '[:lower:]' '[:upper:]' <<< "${CONFIGURATION:0:1}")${CONFIGURATION:1}"

"$SCRIPT_DIR/generate_xcodeproj.sh"
xcodebuild \
  -project "$PACKAGE_DIR/ThermalProbe.xcodeproj" \
  -scheme ThermalProbe \
  -configuration "$XCODE_CONFIGURATION" \
  -destination "$DESTINATION" \
  -derivedDataPath "$DERIVED_DATA_PATH" \
  build

if [[ "$BUILD_ONLY" == true ]]; then
  exit 0
fi

APP_BUNDLE="$DERIVED_DATA_PATH/Build/Products/$XCODE_CONFIGURATION-iphonesimulator/ThermalProbe.app"
[[ -d "$APP_BUNDLE" ]] || { echo "Built app not found: $APP_BUNDLE" >&2; exit 1; }

DEVICE_ID="$(xcrun simctl list devices booted | awk -F '[()]' '/Booted/{print $2; exit}')"
if [[ -z "$DEVICE_ID" ]]; then
  open -a Simulator
  DEVICE_ID="booted"
fi

xcrun simctl install "$DEVICE_ID" "$APP_BUNDLE"
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP_BUNDLE/Info.plist")"
xcrun simctl launch "$DEVICE_ID" "$BUNDLE_ID"
