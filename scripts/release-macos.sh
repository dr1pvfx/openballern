#!/bin/bash
set -euo pipefail

if [[ $# != 4 && !( $# == 6 && $5 == --ultra ) ]]; then
    echo "Usage: scripts/release-macos.sh VERSION BUILD TAG OUTPUT_DIR [--ultra COOKED_APP]" >&2
    echo "Set OPENBALLERN_SIGN_IDENTITY, OPENBALLERN_NOTARY_PROFILE and SPARKLE_BIN." >&2
    exit 2
fi
version="$1"
build="$2"
tag="$3"
output="$4"
tag_version="${tag%%-*}"
if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ || ! "$build" =~ ^[1-9][0-9]{0,8}$ ||
      "$tag_version" != "v$version" || ! "$tag" =~ ^[A-Za-z0-9.-]+$ ]]; then
    echo "Use a numeric version, a positive integer build number and a matching release tag." >&2
    exit 2
fi

: "${OPENBALLERN_SIGN_IDENTITY:?Set the Developer ID Application signing identity}"
: "${OPENBALLERN_NOTARY_PROFILE:?Set the notarytool Keychain profile}"
: "${SPARKLE_BIN:?Set the path to the Sparkle release tools bin directory}"
sparkle_bin="$(cd "$SPARKLE_BIN" && pwd -P)"
mkdir -p "$(dirname "$output")"
output="$(cd "$(dirname "$output")" && pwd -P)/$(basename "$output")"
if [[ -e "$output" || -L "$output" ]]; then
    echo "Output path already exists: $output" >&2
    exit 2
fi

cd "$(dirname "$0")/.."
release_plist="Resources/Info.plist"
feed_url="$(plutil -extract SUFeedURL raw "$release_plist")"
name=openballern
identifier=local.openzwift.ride
archive_name=openballern-macOS-arm64.zip
feed=appcast.xml
if [[ $# == 6 ]]; then
    name="openballern ULTRA"
    identifier=local.openzwift.ride.ultra
    archive_name=openballern-ULTRA-macOS-arm64.zip
    feed=ultra.xml
    feed_url="${feed_url%/*}/$feed"
fi
public_key="$(plutil -extract SUPublicEDKey raw "$release_plist")"
if [[ "$("$sparkle_bin/generate_keys" --account openballern -p)" != "$public_key" ]]; then
    echo "The openballern Keychain signing key does not match SUPublicEDKey." >&2
    exit 1
fi
for previous in Updates/appcast.xml Updates/ultra.xml; do
    if [[ $previous == Updates/ultra.xml && ! -e $previous ]]; then continue; fi
    "$sparkle_bin/sign_update" --account openballern --verify "$previous"
    python3 - "$build" "$previous" <<'PY'
import sys
import xml.etree.ElementTree as ET

namespace = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
items = ET.parse(sys.argv[2]).findall("channel/item")
versions = [int(item.findtext(f"{namespace}version")) for item in items]
if versions and int(sys.argv[1]) <= max(versions):
    sys.exit("The build number must exceed every build already advertised in the appcast.")
PY
done

stage="$(mktemp -d "$(dirname "$output")/.openballern-release.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/artifacts"
app="$stage/$name.app"
OPENBALLERN_APP_OUTPUT="$app" ./scripts/build.sh "${@:5}"
if [[ "$(lipo -archs "$app/Contents/MacOS/openballern")" != arm64 ]]; then
    echo "The macOS release archive expects an Apple silicon build." >&2
    exit 1
fi
plist="$app/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$version" "$plist"
plutil -replace CFBundleVersion -string "$build" "$plist"
plutil -insert SUFeedURL -string "$feed_url" "$plist"
[[ $(plutil -extract CFBundleIdentifier raw "$plist") == "$identifier" ]]

sign() {
    codesign --force --options runtime --timestamp --sign "$OPENBALLERN_SIGN_IDENTITY" "$@"
}
frameworks="$app/Contents/Frameworks"
sparkle="$frameworks/Sparkle.framework/Versions/B"
sign "$sparkle/Autoupdate"
sign "$sparkle/Updater.app"
sign "$sparkle/XPCServices/Downloader.xpc"
sign "$sparkle/XPCServices/Installer.xpc"
sign "$frameworks/Sparkle.framework"
sign "$frameworks/LiveKitWebRTC.framework"
sign "$frameworks/RustLiveKitFFI.framework"
if [[ $# == 6 ]]; then
    helper="$app/Contents/Helpers/BallernUltra.app"
    while IFS= read -r -d '' library; do
        sign "$library"
    done < <(find "$helper" -type f -name '*.dylib' -print0)
    sign "$helper"
    codesign --verify --deep --strict "$helper"
fi
sign --entitlements Resources/Release.entitlements "$app"
codesign --verify --deep --strict "$app"

submission="$stage/submission.zip"
./scripts/heavy -- ditto -c -k --keepParent "$app" "$submission"
receipt="$stage/notary.json"
xcrun notarytool submit "$submission" --keychain-profile "$OPENBALLERN_NOTARY_PROFILE" \
    --no-wait --output-format json > "$receipt"
submission_id="$(plutil -extract id raw "$receipt")"
echo "Waiting for Apple notarization: $submission_id"
if ! xcrun notarytool wait "$submission_id" --keychain-profile "$OPENBALLERN_NOTARY_PROFILE" \
    --output-format json > "$receipt" && ! plutil -extract status raw "$receipt" >/dev/null 2>&1; then
    echo "Could not retrieve the result of Apple notarization job $submission_id." >&2
    exit 1
fi
status="$(plutil -extract status raw "$receipt")"
if [[ "$status" != Accepted ]]; then
    echo "Apple returned $status for notarization job $submission_id." >&2
    xcrun notarytool log "$submission_id" --keychain-profile "$OPENBALLERN_NOTARY_PROFILE" >&2
    exit 1
fi
xcrun stapler staple "$app"

archive="$stage/artifacts/$archive_name"
./scripts/heavy -- bash -ec '
    ditto -c -k --keepParent "$1" "$2"
    ditto -x -k "$2" "$3"
' bash "$app" "$archive" "$stage/verify"
extracted="$stage/verify/$name.app"
codesign --verify --deep --strict "$extracted"
xcrun stapler validate "$extracted"
spctl --assess --type execute --verbose=2 "$extracted"
syspolicy_check distribution "$extracted"
# Exercise hardened-runtime library loading without starting a ride or UI.
"$extracted/Contents/MacOS/openballern" --mcp </dev/null

download_url="https://github.com/dr1pvfx/openballern/releases/download/$tag/"
appcast="$stage/artifacts/$feed"
./scripts/heavy -- "$sparkle_bin/generate_appcast" --account openballern \
    --maximum-deltas 0 --download-url-prefix "$download_url" -o "$appcast" "$stage/artifacts"
"$sparkle_bin/sign_update" --account openballern --verify "$appcast"
python3 - "$appcast" "$build" "$download_url$(basename "$archive")" "$identifier" > "$stage/signature" <<'PY'
import sys
import xml.etree.ElementTree as ET

namespace = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
channel = ET.parse(sys.argv[1]).getroot().find("channel")
assert channel.findtext(f"{namespace}bundleIdentifier") == sys.argv[4]
item, = channel.findall("item")
assert item.findtext(f"{namespace}version") == sys.argv[2]
enclosure = item.find("enclosure")
assert enclosure.get("url") == sys.argv[3]
print(enclosure.attrib[f"{namespace}edSignature"])
PY
"$sparkle_bin/sign_update" --account openballern --verify "$archive" "$(cat "$stage/signature")"
(
    cd "$stage/artifacts"
    shasum -a 256 "$archive_name" > SHA256SUMS-macOS
)
python3 - "$stage/artifacts" "$output" <<'PY'
import os
import sys

if os.path.lexists(sys.argv[2]):
    sys.exit(f"Output path appeared during the build: {sys.argv[2]}")
os.rename(sys.argv[1], sys.argv[2])
PY
echo "Apple notarization accepted: $submission_id"
echo "$output"
