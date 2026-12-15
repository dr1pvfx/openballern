#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -z ${OPENBALLERN_HEAVY_TICKET:-} ]]; then
    exec ./scripts/heavy -- ./scripts/build.sh "$@"
fi
configuration=release
bundle=openballern.app
renderer=
if [[ $# == 1 && $1 == --dev ]]; then
    configuration=debug
    bundle=openballern-dev.app
elif [[ $# == 2 && $1 == --ultra ]]; then
    bundle="openballern ULTRA.app"
    renderer=$2
    test -f "$renderer/Contents/Info.plist"
    test -s "$renderer/Contents/UE/BallernUltra/Content/Paks/BallernUltra-Mac.ucas"
    executable=$(plutil -extract CFBundleExecutable raw "$renderer/Contents/Info.plist")
    [[ $executable == BallernUltra* && -x "$renderer/Contents/MacOS/$executable" ]]
elif [[ $# != 0 ]]; then
    echo "Usage: $0 [--dev | --ultra COOKED_APP]" >&2
    exit 2
fi
app="${OPENBALLERN_APP_OUTPUT:-$PWD/dist/$bundle}"
swift_build=(swift build -c "$configuration" -j "$OPENBALLERN_JOBS" --product openballern)
if [[ -n $renderer ]]; then
    swift_build+=(-Xswiftc -DOPENBALLERN_ULTRA)
fi
if [[ $configuration == release ]]; then
    swift_build+=(-Xswiftc -file-prefix-map -Xswiftc "$PWD=."
                  -Xswiftc -debug-prefix-map -Xswiftc "$PWD=.")
fi
"${swift_build[@]}"
products="$(swift build -c "$configuration" --show-bin-path)"
bin="$products/openballern"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/Worlds" "$app/Contents/Frameworks"
# SwiftPM links LiveKit's dynamic libraries with @rpath. Bundle and sign
# them inside-out so the app also launches away from the build directory.
for framework in LiveKitWebRTC RustLiveKitFFI; do
    target="$app/Contents/Frameworks/$framework.framework"
    ditto --norsrc --noextattr "$products/$framework.framework" "$target"
    codesign --force --sign - "$target"
done
ditto --norsrc --noextattr "$products/LiveKit_LiveKit.bundle" "$app/Contents/Resources/LiveKit_LiveKit.bundle"
ditto --norsrc --noextattr "$products/Sparkle.framework" "$app/Contents/Frameworks/Sparkle.framework"
cp -X Resources/Info.plist "$app/Contents/"
# The release script restores the feed URL before signing with Developer ID.
plutil -remove SUFeedURL "$app/Contents/Info.plist"
if [[ -n $renderer ]]; then
    plutil -replace CFBundleIdentifier -string local.openzwift.ride.ultra "$app/Contents/Info.plist"
    for key in CFBundleName CFBundleDisplayName; do
        plutil -replace "$key" -string "openballern ULTRA" "$app/Contents/Info.plist"
    done
    helper="$app/Contents/Helpers/BallernUltra.app"
    [[ ! -e $helper ]] || { echo "Use a fresh ULTRA output path." >&2; exit 1; }
    mkdir -p "$app/Contents/Helpers"
    ditto --norsrc --noextattr "$renderer" "$helper"
    plutil -replace CFBundleIdentifier -string local.openzwift.ride.ultra.renderer "$helper/Contents/Info.plist"
    codesign --force --sign - "$helper"
fi
cp -X Resources/Land.json Resources/Hamburg.gpx Resources/Freehub.wav "$app/Contents/Resources/"
cp -X Resources/Worlds/*.jpg "$app/Contents/Resources/Worlds/"
mkdir -p "$app/Contents/Resources/RSVE/Tracks" "$app/Contents/Resources/RSVE/Maps"
cp -X Resources/RSVE/Tracks/*.gpx Resources/RSVE/Tracks/README.md "$app/Contents/Resources/RSVE/Tracks/"
cp -X Resources/RSVE/Maps/*.map Resources/RSVE/Maps/*.jpg "$app/Contents/Resources/RSVE/Maps/"
mkdir -p "$app/Contents/Resources/Vegetation"
cp -X Resources/Vegetation/*.veg Resources/Vegetation/*.detail Resources/Vegetation/README.md "$app/Contents/Resources/Vegetation/"
cp -X scripts/map-tiles.py scripts/photo-map.py MapStudio.md Photogrammetry.md RSVEImagery.md RSVESurvey.md "$app/Contents/Resources/"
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
