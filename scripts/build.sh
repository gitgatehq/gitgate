#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Keep local source and object paths out of the signed executable.
swift build -c release -debug-info-format none -Xlinker -rpath -Xlinker @executable_path/../Frameworks
bin=$(swift build -c release --show-bin-path)
output="${GITGATE_OUTPUT_DIR:-dist}"
if [[ -n "${GITGATE_PROFILE:-}${GITGATE_ENTITLEMENTS:-}" ]]; then
    : "${GITGATE_SIGNING_IDENTITY:?Set the signing identity}" "${GITGATE_PROFILE:?Set the Mac profile}" "${GITGATE_ENTITLEMENTS:?Set the entitlements}"
fi

# Assemble a fresh bundle so switching signing modes cannot reuse a profile.
mkdir -p "$output"
stage=$(mktemp -d "$output/.build.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/GitGate.app"
icons=.build/GitGate.iconset
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Frameworks" "$icons"
swiftc Sources/GitGate/UI/GateMark.swift scripts/icon/main.swift -o .build/gitgate-icon
.build/gitgate-icon "$icons"
iconutil -c icns "$icons" -o "$app/Contents/Resources/GitGate.icns"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp LICENSE Resources/logo-white.png "$app/Contents/Resources/"
install -m 755 "$bin/GitGate" "$app/Contents/MacOS/GitGate"

# Only distribution builds should offer to replace themselves with a published app.
if [[ ${1:-} != --release ]]; then
    plutil -remove SUFeedURL "$app/Contents/Info.plist"
fi

# Sparkle runs in-process in this non-sandboxed app. Sign nested code inside out.
framework="$app/Contents/Frameworks/Sparkle.framework"
rsync -a --delete-excluded --exclude Headers --exclude PrivateHeaders --exclude Modules --exclude XPCServices \
    "$bin/Sparkle.framework/" "$framework/"
cp .build/artifacts/sparkle/Sparkle/LICENSE "$app/Contents/Resources/Sparkle-LICENSE"
sign=(codesign --force --sign "${GITGATE_SIGNING_IDENTITY:--}")
if [[ -n "${GITGATE_SIGNING_IDENTITY:-}" ]]; then sign+=(--options runtime); fi
if [[ -z "${GITGATE_PROFILE:-}" ]]; then sign+=(--timestamp=none); fi
for target in "$framework/Versions/Current/Autoupdate" "$framework/Versions/Current/Updater.app" "$framework"; do
    "${sign[@]}" "$target"
done

if [[ -n "${GITGATE_PROFILE:-}" ]]; then
    # Apple's application identifier includes the App ID prefix before the bundle ID.
    app_id=$(/usr/libexec/PlistBuddy -c 'Print :com.apple.application-identifier' "$GITGATE_ENTITLEMENTS")
    plutil -replace CFBundleIdentifier -string "${app_id#*.}" "$app/Contents/Info.plist"
    cp "$GITGATE_PROFILE" "$app/Contents/embedded.provisionprofile"
    sign+=(--entitlements "$GITGATE_ENTITLEMENTS")
fi
"${sign[@]}" "$app"
codesign --verify --deep --strict "$app"
destination="$output/GitGate.app"
[[ ! -L "$destination" ]] || { echo "Refusing to overwrite a symlink" >&2; exit 1; }
rsync -a --checksum --delete "$app/" "$destination/"
codesign --verify --deep --strict "$destination"
echo "$destination"
