#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ -f .env.release ]]; then
    source ./.env.release
fi
: "${GITGATE_SIGNING_IDENTITY:?Set the Developer ID Application identity}"
: "${GITGATE_PROFILE:?Set the provisioning profile path}"
: "${GITGATE_ENTITLEMENTS:?Set the entitlements path}"
: "${GITGATE_NOTARY_PROFILE:?Set the notarytool Keychain profile name}"
export GITGATE_SIGNING_IDENTITY GITGATE_PROFILE GITGATE_ENTITLEMENTS

version=$(plutil -extract CFBundleShortVersionString raw -o - Resources/Info.plist)
feed=$(plutil -extract SUFeedURL raw -o - Resources/Info.plist)
sparkle=.build/artifacts/sparkle/Sparkle/bin
image="GitGate-$version-arm64.dmg"

command -v uvx >/dev/null || { echo "Install uv with Homebrew." >&2; exit 1; }
[[ $(uname -m) == arm64 ]] || { echo "Build the Apple silicon release on arm64." >&2; exit 1; }
[[ ! -e "dist/$image" ]] || { echo "dist/$image already exists." >&2; exit 1; }
[[ "$feed" == https://*/releases/latest/download/appcast.xml ]] || { echo "Check SUFeedURL." >&2; exit 1; }
[[ -r "$GITGATE_PROFILE" && -r "$GITGATE_ENTITLEMENTS" ]] || { echo "Missing signing files. See docs/development.md." >&2; exit 1; }
team_id=$(/usr/libexec/PlistBuddy -c 'Print :com.apple.developer.team-identifier' "$GITGATE_ENTITLEMENTS")
app_id=$(/usr/libexec/PlistBuddy -c 'Print :com.apple.application-identifier' "$GITGATE_ENTITLEMENTS")
if [[ ! "$team_id" =~ ^[A-Z0-9]{10}$ || ! "$app_id" =~ ^[A-Z0-9]{10}\.[A-Za-z0-9.-]+$ ]]; then
    echo "Invalid team or application identifier in the entitlements." >&2
    exit 1
fi
swift package resolve
public_key=$("$sparkle/generate_keys" --account GitGate -p)
[[ "$public_key" == "$(plutil -extract SUPublicEDKey raw -o - Resources/Info.plist)" ]] || {
    echo "The Sparkle signing key does not match SUPublicEDKey." >&2; exit 1
}
xcrun notarytool history --keychain-profile "$GITGATE_NOTARY_PROFILE" >/dev/null

# Package in isolation so a failed submission cannot leave a partial release in dist.
mkdir -p .build dist
stage=$(mktemp -d "$PWD/.build/package.XXXXXX")
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/disk" "$stage/updates"
GITGATE_OUTPUT_DIR="$stage/disk" scripts/build.sh --release
app="$stage/disk/GitGate.app"
codesign --verify --strict -R="anchor apple generic and identifier \"${app_id#*.}\" and certificate leaf[subject.OU] = \"$team_id\" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists" "$app"
installer="$PWD/scripts/installer"
(
    cd "$stage/disk"
    swift "$installer/background.swift"
    uvx dmgbuild@2.0.0 -s "$installer/layout.json" GitGate "$stage/updates/$image"
)
dmg="$stage/updates/$image"
codesign --sign "$GITGATE_SIGNING_IDENTITY" --timestamp "$dmg"
xcrun notarytool submit "$dmg" --keychain-profile "$GITGATE_NOTARY_PROFILE" --wait
xcrun stapler staple "$dmg"
xcrun stapler validate "$dmg"
spctl --assess --type open --context context:primary-signature "$dmg"

# Sign the final stapled bytes. The stable feed points to the versioned DMG.
cp docs/release-notes.md "$stage/updates/${image%.dmg}.md"
"$sparkle/generate_appcast" --account GitGate --maximum-deltas 0 --embed-release-notes \
    --download-url-prefix "${feed%/latest/download/appcast.xml}/download/v$version/" "$stage/updates"
"$sparkle/sign_update" --account GitGate --verify "$stage/updates/appcast.xml"
signature=$(xmllint --xpath 'string(//enclosure/@*[local-name()="edSignature"])' "$stage/updates/appcast.xml")
"$sparkle/sign_update" --account GitGate --verify "$dmg" "$signature"
mv "$dmg" "$stage/updates/appcast.xml" dist/
(cd dist && shasum -a 256 "$image" > "$image.sha256")
echo "Attach dist/$image, dist/$image.sha256 and dist/appcast.xml to v$version."
