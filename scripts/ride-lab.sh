#!/bin/bash
# Stage the portable ride for the website and standalone desktop launchers.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -z ${OPENBALLERN_HEAVY_TICKET:-} ]]; then
    exec ./scripts/heavy -- ./scripts/ride-lab.sh "$@"
fi
case "${1:-all}" in
    all|web|desktop) target=${1:-all} ;;
    *) echo "Usage: $0 [all|web|desktop]" >&2; exit 2 ;;
esac
out="$PWD/dist/ride-lab"
mkdir -p "$out"
stage=$(mktemp -d)
trap 'rm -r "$stage"' EXIT

if [[ $target != desktop ]]; then
    if [[ $(uname) != Darwin ]]; then
        echo 'Export the scene on macOS, or stage dist/ride-lab/web and use desktop.' >&2
        exit 1
    fi
    # The exporter links the native SwiftPM Modules and Objects.LinkFileList
    # directly. Newer toolchains default to a different build directory layout.
    swift build --build-system native -j "$OPENBALLERN_JOBS" --product openballern
    bin=$(swift build --build-system native --show-bin-path)
    # SwiftPM renames the app entry point to OpenZwift_main. Link against the
    # same objects without SwiftPM's alias to main. The exporter owns main.
    flags=()
    if [[ -d "$bin/LiveKitWebRTC.framework" ]]; then
        flags+=(-F "$bin" -framework LiveKitWebRTC -framework RustLiveKitFFI
                -Xlinker -rpath -Xlinker "$bin"
                -Xcc "-fmodule-map-file=$bin/LKObjCHelpers.build/module.modulemap"
                -Xcc "-fmodule-map-file=$bin/CLiveKitProto.build/module.modulemap")
    fi
    # Apple silicon app objects reference the local coach. Only the Mac
    # exporter needs its runtime, never the generated WebGL assets.
    if [[ -d "$bin/llama.framework" ]]; then
        flags+=(-framework llama)
    fi
    swiftc -parse-as-library -O -target "$(uname -m)-apple-macosx14.0" -I "$bin/Modules" \
        ${flags[@]+"${flags[@]}"} Platforms/Export.swift -Xlinker -filelist \
        -Xlinker "$bin/openballern.product/Objects.LinkFileList" -o "$stage/export"
    mkdir "$stage/web"
    # Include the upstream Apache license and verify the exact UMD distribution.
    sdk="$PWD/.build/livekit-client-2.26.3.tgz"
    if [[ ! -f "$sdk" ]]; then
        curl --fail --silent --show-error https://registry.npmjs.org/livekit-client/-/livekit-client-2.26.3.tgz -o "$stage/sdk.tgz"
        mv "$stage/sdk.tgz" "$sdk"
    fi
    echo "b6a855c72ebdb865d02c50f7d82ade5df1515ad31dc3039f5cc425860ae936c9  $sdk" | shasum -a 256 -c -
    {
        echo '/*! LiveKit Client 2.26.3'
        tar -xzOf "$sdk" package/LICENSE
        echo '*/'
        tar -xzOf "$sdk" package/dist/livekit-client.umd.js
    } > "$stage/web/livekit.js"
    "$stage/export" "$stage/web"
    # Keep argument lists short even with thousands of blocks under a long TMPDIR.
    (cd "$stage/web" && gzip -n -6 world-{0..185} bike-?? parts-?? rider style-?? fit-?-?? road-??? road-????)
    cp Resources/RSVE/Tracks/{Nikolausfahrt,Hausrunde,Deichrundfahrt,Sonntagsrunde50,Sonntagsrunde100}.gpx Resources/Hamburg.gpx "$stage/web/"
    cp Platforms/web/{ride.css,ride.js,scene.js,session.js,setup.js,bike.js,room.js,activity.js,account.js,library.js,routes.js,media.js,trainer.js,garage.js,fitting.js,click.js,studio.js} Website/assets/mark.svg "$stage/web/"
    if [[ -n ${OPENBALLERN_PHYSICS_WASM:-} ]]; then
        node Platforms/physics/check.cjs "$OPENBALLERN_PHYSICS_WASM"
        cp "$OPENBALLERN_PHYSICS_WASM" "$stage/web/physics.wasm"
        sed 's/<body>/<body data-physics>/' Platforms/web/index.html > "$stage/web/index.html"
    else
        cp Platforms/web/index.html "$stage/web/"
    fi
    mkdir -p "$out/web"
    # Replace only the named generated assets. Never collect unrelated files.
    if [[ -f "$out/web/physics.wasm" && ! -f "$stage/web/physics.wasm" ]]; then
        unlink "$out/web/physics.wasm"
    fi
    (cd "$stage/web" && cp ./* "$out/web/")
    echo "$out/web"
fi
if [[ $target == web ]]; then exit 0; fi

# Stage a strict allowlist in an isolated Go module, including when rebuilding
# from an existing scene on a non-Mac host.
mkdir -p "$stage/launcher/web"
cp Platforms/launcher/{go.mod,main.go,bridge.go,main_test.go,bridge_test.go} "$stage/launcher/"
deploy/stage-ride.sh "$out/web" "$stage/launcher/web"
cd "$stage/launcher"
export CGO_ENABLED=0
go test ./...
build() {
    go build -trimpath -buildvcs=false -ldflags="-s -w" -o "$1" .
}
build "$out/ride-local"
"$out/ride-local" -check
GOOS=windows GOARCH=amd64 build "$out/ride-windows-amd64.exe"
GOOS=linux GOARCH=amd64 build "$out/ride-linux-amd64"
echo "$out"
