#!/usr/bin/env bash
set -euo pipefail
release_dir="$PWD/ThermalProbe/.dist/testflight"
archive="$release_dir/Toastscope.xcarchive"

case "${1:-}" in
  archive)
    : "${DEVELOPMENT_TEAM:?Set DEVELOPMENT_TEAM to your Apple Developer Team ID.}"
    [[ $# -eq 1 ]] || exit 2
    mkdir -p "$release_dir"
    ThermalProbe/scripts/generate_xcodeproj.sh
    exec xcodebuild -project ThermalProbe/ThermalProbe.xcodeproj -scheme ThermalProbe \
      -configuration Release -destination 'generic/platform=iOS' \
      -derivedDataPath "$release_dir/DerivedData" -archivePath "$archive" \
      -allowProvisioningUpdates DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" \
      P2_DRIVER_ENTITLEMENTS=Driver/P2USBDriver.Distribution.entitlements archive
    ;;
  export|upload)
    [[ $# -eq 1 ]] || exit 2
    [[ -f "$archive/Info.plist" ]] || { echo "Create the TestFlight archive first." >&2; exit 1; }
    options="$release_dir/ExportOptions-$1.plist"
    cat > "$options" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>$1</string>
  <key>signingStyle</key><string>automatic</string>
</dict></plist>
PLIST
    exec xcodebuild -exportArchive -archivePath "$archive" \
      -exportPath "$release_dir/$1" -exportOptionsPlist "$options" -allowProvisioningUpdates
    ;;
  *) echo 'Usage: ./run.sh --testflight {archive|export|upload}' >&2; exit 2 ;;
esac
