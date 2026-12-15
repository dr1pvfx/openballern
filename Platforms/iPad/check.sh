#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
if [[ -z ${OPENBALLERN_HEAVY_TICKET:-} ]]; then
    exec scripts/heavy -- Platforms/iPad/check.sh "$@"
fi
: "${1:?Pass the UUID of a dedicated iPad simulator}"
xcodegen generate --spec Platforms/iPad/project.yml
xcodebuild -project Platforms/iPad/openballern.xcodeproj -scheme openballern \
    -destination "platform=iOS Simulator,id=$1" -configuration Debug \
    -derivedDataPath .build/ipad -jobs "$OPENBALLERN_JOBS" -quiet build
xcrun simctl bootstatus "$1" -b
xcrun simctl install "$1" .build/ipad/Build/Products/Debug-iphonesimulator/openballern.app
# simctl can exit successfully even if the simulator process crashed.
log=$(mktemp .build/ipad-check.XXXXXXXX)
trap 'rm -f "$log"' EXIT
xcrun simctl launch --console --terminate-running-process "$1" wtf.finn.openballern --check-ride | tee "$log"
grep -q '^iPad ride checks passed' "$log"
