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
image="dist/GitGate-$version-$(uname -m).dmg"

command -v create-dmg >/dev/null || { echo "Install create-dmg with Homebrew." >&2; exit 1; }
[[ ! -e "$image" ]] || { echo "$image already exists." >&2; exit 1; }
[[ -r "$GITGATE_PROFILE" && -r "$GITGATE_ENTITLEMENTS" ]] || { echo "Missing signing files. See docs/development.md." >&2; exit 1; }
team_id=$(/usr/libexec/PlistBuddy -c 'Print :com.apple.developer.team-identifier' "$GITGATE_ENTITLEMENTS")
app_id=$(/usr/libexec/PlistBuddy -c 'Print :com.apple.application-identifier' "$GITGATE_ENTITLEMENTS")
if [[ ! "$team_id" =~ ^[A-Z0-9]{10}$ || ! "$app_id" =~ ^[A-Z0-9]{10}\.[A-Za-z0-9.-]+$ ]]; then
    echo "Invalid team or application identifier in the entitlements." >&2
    exit 1
fi
xcrun notarytool history --keychain-profile "$GITGATE_NOTARY_PROFILE" >/dev/null

# Give create-dmg only this signed app. The rest of dist contains local builds and previews.
mkdir -p .build dist
stage=$(mktemp -d "$PWD/.build/package.XXXXXX")
trap 'rm -rf "$stage"' EXIT
GITGATE_OUTPUT_DIR="$stage" scripts/build.sh
codesign --verify --strict -R="anchor apple generic and identifier \"${app_id#*.}\" and certificate leaf[subject.OU] = \"$team_id\" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists" "$stage/GitGate.app"
create-dmg --volname GitGate --volicon "$stage/GitGate.app/Contents/Resources/GitGate.icns" \
    --app-drop-link 380 160 --skip-jenkins --no-internet-enable \
    --codesign "$GITGATE_SIGNING_IDENTITY" --notarize "$GITGATE_NOTARY_PROFILE" "$image" "$stage"
xcrun stapler validate "$image"
spctl --assess --type open --context context:primary-signature "$image"
(cd dist && shasum -a 256 "${image##*/}" > "${image##*/}.sha256")
echo "$PWD/$image"
