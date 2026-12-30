#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -z ${OPENBALLERN_HEAVY_TICKET:-} ]]; then
    exec ./scripts/heavy -- ./scripts/build.sh "$@"
fi
configuration=release
bundle=openballern.app
if [[ $# == 1 && $1 == --dev ]]; then
    configuration=debug
    bundle=openballern-dev.app
elif [[ $# != 0 ]]; then
    echo "Usage: $0 [--dev]" >&2
    exit 2
fi
app="${OPENBALLERN_APP_OUTPUT:-$PWD/dist/$bundle}"
swift_build=(swift build -c "$configuration" -j "$OPENBALLERN_JOBS" --product openballern)
if [[ $configuration == release ]]; then
    swift_build+=(-Xswiftc -file-prefix-map -Xswiftc "$PWD=."
                  -Xswiftc -debug-prefix-map -Xswiftc "$PWD=.")
fi
"${swift_build[@]}"
products="$(swift build -c "$configuration" --show-bin-path)"
bin="$products/openballern"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/Worlds" "$app/Contents/Frameworks"
# Reused app bundles may still contain the retired text engine.
rm -rf "$app/Contents/Frameworks/llama.framework"
rm -f "$app/Contents/Resources/llama-LICENSE.txt"
# SwiftPM links LiveKit's dynamic libraries with @rpath. Bundle and sign
# them inside-out so the app also launches away from the build directory.
frameworks=(LiveKitWebRTC RustLiveKitFFI)
if [[ $(uname -m) == arm64 ]]; then
    # Keep the newer Core ML deployment target out of the main executable.
    # Package only the speech engine. The rider opts in to the voice download.
    voice=Platforms/CoachVoice
    swift build --package-path "$voice" -c release -j "$OPENBALLERN_JOBS" --product CoachVoice \
        -Xswiftc -file-prefix-map -Xswiftc "$PWD=." -Xswiftc -debug-prefix-map -Xswiftc "$PWD=."
    voice_bin="$(swift build --package-path "$voice" -c release --show-bin-path)/CoachVoice"
    mkdir -p "$app/Contents/Helpers"
    helper="$app/Contents/Helpers/CoachVoice"
    cp -X "$voice_bin" "$helper"
    xcrun strip -S -x "$helper"
    if LC_ALL=C grep -aFq "$PWD" "$helper"; then
        echo "Build machine paths detected in the voice helper." >&2
        exit 1
    fi
    codesign --force --sign - "$helper"
    cp -X Resources/Phonon-LICENSE.txt "$app/Contents/Resources/"
fi
for framework in "${frameworks[@]}"; do
    target="$app/Contents/Frameworks/$framework.framework"
    ditto --norsrc --noextattr "$products/$framework.framework" "$target"
    codesign --force --sign - "$target"
done
ditto --norsrc --noextattr "$products/LiveKit_LiveKit.bundle" "$app/Contents/Resources/LiveKit_LiveKit.bundle"
ditto --norsrc --noextattr "$products/Sparkle.framework" "$app/Contents/Frameworks/Sparkle.framework"
cp -X Resources/Info.plist "$app/Contents/"
# The release script restores the feed URL before signing with Developer ID.
plutil -remove SUFeedURL "$app/Contents/Info.plist"
cp -X Resources/Land.json Resources/Hamburg.gpx "$app/Contents/Resources/"
cp -X Resources/Worlds/*.jpg "$app/Contents/Resources/Worlds/"
mkdir -p "$app/Contents/Resources/GrandPrix"
cp -X Resources/GrandPrix/{layouts,surroundings,Nordschleife}.json Resources/GrandPrix/*.md "$app/Contents/Resources/GrandPrix/"
mkdir -p "$app/Contents/Resources/RSVE/Tracks" "$app/Contents/Resources/RSVE/Maps"
cp -X Resources/RSVE/Tracks/*.gpx Resources/RSVE/Tracks/README.md "$app/Contents/Resources/RSVE/Tracks/"
cp -X Resources/RSVE/Maps/*.map Resources/RSVE/Maps/*.jpg "$app/Contents/Resources/RSVE/Maps/"
mkdir -p "$app/Contents/Resources/Vegetation"
cp -X Resources/Vegetation/*.veg Resources/Vegetation/*.detail Resources/Vegetation/README.md "$app/Contents/Resources/Vegetation/"
cp -X scripts/map-tiles.py MapStudio.md RSVEImagery.md RSVESurvey.md "$app/Contents/Resources/"
executable="$app/Contents/MacOS/openballern"
cp -X "$bin" "$executable"
if [[ $configuration == release ]]; then
    # Strip the bundle copy to remove absolute paths added by the linker.
    xcrun strip -S -x "$executable"
    if LC_ALL=C grep -aEq '/Users/|/var/folders/' "$executable"; then
        echo "Build machine paths detected in the release binary." >&2
        exit 1
    fi
fi
swiftc -parse-as-library Sources/OpenZwift/Interface/BallernMark.swift scripts/icon.swift -o .build/make-icon
.build/make-icon .build/openballern.iconset
iconutil -c icns .build/openballern.iconset -o "$app/Contents/Resources/openballern.icns"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
echo "$app"
