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
    swift build -j "$OPENBALLERN_JOBS" --product openballern
    bin=$(swift build --show-bin-path)
    # SwiftPM renames the app entry point to OpenZwift_main. Link against the
    # same objects without SwiftPM's alias to main. The exporter owns main.
    flags=()
    if [[ -d "$bin/LiveKitWebRTC.framework" ]]; then
        flags+=(-F "$bin" -framework LiveKitWebRTC -framework RustLiveKitFFI
                -Xlinker -rpath -Xlinker "$bin"
                -Xcc "-fmodule-map-file=$bin/LKObjCHelpers.build/module.modulemap"
                -Xcc "-fmodule-map-file=$bin/CLiveKitProto.build/module.modulemap")
    fi
    swiftc -parse-as-library -O -target "$(uname -m)-apple-macosx14.0" -I "$bin/Modules" \
        ${flags[@]+"${flags[@]}"} Platforms/Export.swift -Xlinker -filelist \
        -Xlinker "$bin/openballern.product/Objects.LinkFileList" -o "$stage/export"
    mkdir "$stage/web"
    "$stage/export" "$stage/web"
    gzip -n -6 "$stage"/web/{scene,coast-??}
    cp Platforms/web/{ride.css,ride.js,scene.js} Website/assets/mark.svg "$stage/web/"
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
    cp "$stage"/web/* "$out/web/"
    echo "$out/web"
fi
if [[ $target == web ]]; then exit 0; fi

# Stage a strict allowlist in an isolated Go module, including when rebuilding
# from an existing scene on a non-Mac host.
mkdir -p "$stage/launcher/web"
cp Platforms/launcher/{go.mod,main.go,main_test.go} "$stage/launcher/"
cp "$out"/web/{index.html,ride.css,ride.js,scene.js,mark.svg,scene.gz,coast-{0..7}{0..9}.gz} "$stage/launcher/web/"
if grep -q 'data-physics' "$out/web/index.html"; then
    cp "$out/web/physics.wasm" "$stage/launcher/web/"
fi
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
