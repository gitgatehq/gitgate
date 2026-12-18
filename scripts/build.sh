#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Keep local source and object paths out of the signed executable.
swift build -c release -debug-info-format none
app=dist/GitGate.app
if [[ -n "${GITGATE_PROFILE:-}${GITGATE_ENTITLEMENTS:-}" ]]; then
    : "${GITGATE_SIGNING_IDENTITY:?Set the signing identity}" "${GITGATE_PROFILE:?Set the Mac profile}" "${GITGATE_ENTITLEMENTS:?Set the entitlements}"
    app="${GITGATE_OUTPUT_DIR:-dist/provisioned}/GitGate.app"
elif [[ -n "${GITGATE_SIGNING_IDENTITY:-}" ]]; then
    app=dist/development/GitGate.app
fi
icons=.build/GitGate.iconset
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$icons"
swiftc Sources/GitGate/UI/GateMark.swift scripts/icon/main.swift -o .build/gitgate-icon
.build/gitgate-icon "$icons"
iconutil -c icns "$icons" -o "$app/Contents/Resources/GitGate.icns"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp LICENSE "$app/Contents/Resources/"
install -m 755 "$(swift build -c release --show-bin-path)/GitGate" "$app/Contents/MacOS/GitGate"
if [[ -n "${GITGATE_PROFILE:-}" ]]; then
    # Apple's application identifier includes the App ID prefix before the bundle ID.
    app_id=$(/usr/libexec/PlistBuddy -c 'Print :com.apple.application-identifier' "$GITGATE_ENTITLEMENTS")
    plutil -replace CFBundleIdentifier -string "${app_id#*.}" "$app/Contents/Info.plist"
    cp "$GITGATE_PROFILE" "$app/Contents/embedded.provisionprofile"
    codesign --force --sign "$GITGATE_SIGNING_IDENTITY" --options runtime --entitlements "$GITGATE_ENTITLEMENTS" "$app"
else
    codesign --force --sign "${GITGATE_SIGNING_IDENTITY:--}" --timestamp=none --options runtime "$app"
fi
codesign --verify --strict "$app"
echo "$app"
