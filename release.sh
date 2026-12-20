#!/bin/bash
# Called only by the protected release job, after the normal Release build.
set -euo pipefail
[[ ${GITHUB_ACTIONS:-} == true && ${GITHUB_REF_TYPE:-} == tag ]]
: "${DEVELOPER_ID_P12_BASE64:?}" "${DEVELOPER_ID_PASSWORD:?}"
: "${ASC_KEY_BASE64:?}" "${ASC_KEY_ID:?}" "${ASC_ISSUER_ID:?}"

scratch=$(mktemp -d "$RUNNER_TEMP/skypaste.XXXXXXXX")
keychain="$scratch/signing.keychain-db"
cleanup() {
    security delete-keychain "$keychain" 2>/dev/null || true
    rm -rf "$scratch"
}
trap cleanup EXIT

printf '%s' "$DEVELOPER_ID_P12_BASE64" | base64 -D > "$scratch/developer.p12"
printf '%s' "$ASC_KEY_BASE64" | base64 -D > "$scratch/AuthKey.p8"
unset DEVELOPER_ID_P12_BASE64 ASC_KEY_BASE64
password=$(openssl rand -hex 24)
security create-keychain -p "$password" "$keychain"
security unlock-keychain -p "$password" "$keychain"
security import "$scratch/developer.p12" -k "$keychain" -P "$DEVELOPER_ID_PASSWORD" -T /usr/bin/codesign
unset DEVELOPER_ID_PASSWORD
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$keychain" >/dev/null
identity=$(security find-identity -v -p codesigning "$keychain" | awk '/"Developer ID Application: / {print $2}')
[[ "$identity" =~ ^[0-9A-F]{40}$ ]] || { echo "Expected one Developer ID Application identity" >&2; exit 1; }

for helper in "$APP/Contents/Helpers/SkyPasteCapture" "$APP/Contents/Helpers/SkyPasteCaptureLimiter"; do
    codesign --force --keychain "$keychain" --sign "$identity" --options runtime --timestamp "$helper"
done
codesign --force --keychain "$keychain" --sign "$identity" --options runtime --timestamp "$APP"
codesign --verify --strict "$APP"

# Keep the MIT notice beside the signed app.
dmg="$RUNNER_TEMP/Sky-Paste-$GITHUB_REF_NAME.dmg"
mkdir "$scratch/image"
ditto "$APP" "$scratch/image/Sky Paste.app"
ln -s /Applications "$scratch/image/Applications"
cp LICENSE "$scratch/image/LICENSE.txt"
hdiutil create -volname "Sky Paste" -srcfolder "$scratch/image" -format UDZO "$dmg"
codesign --keychain "$keychain" --sign "$identity" --timestamp "$dmg"
codesign --verify --strict "$dmg"

status=$(xcrun notarytool submit "$dmg" --key "$scratch/AuthKey.p8" \
    --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID" --wait --no-progress --output-format plist |
    plutil -extract status raw -)
[[ "$status" == Accepted ]] || { echo "Notarization status: $status" >&2; exit 1; }
xcrun stapler staple "$dmg"
xcrun stapler validate "$dmg"
spctl --assess --type open --context context:primary-signature "$dmg"
