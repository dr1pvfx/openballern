#!/bin/bash
# Build the standalone ride lab kernel with the Swift.org WebAssembly SDK.
set -euo pipefail
cd "$(dirname "$0")/../.."
if [[ -z "${OPENBALLERN_HEAVY_TICKET:-}" ]]; then
    exec scripts/heavy -- Platforms/physics/build.sh "$@"
fi

swiftc=${WASM_SWIFTC:-swiftc}
ld=${WASM_LD:-wasm-ld}
version=6.4.2
bundle=swift-$version-RELEASE_wasm
stage="$PWD/.build/portable-physics"
sdk=${WASM_SDK:-"$stage/$bundle.artifactbundle/$bundle/wasm32-unknown-wasip1"}
if [[ ! -d "$sdk/WASI.sdk" ]]; then
    echo "Missing Swift $version WebAssembly SDK. See Platforms/physics/README.md." >&2
    exit 1
fi

mkdir -p "$stage"
tmp=$(mktemp -d "$stage/build.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
"$swiftc" -target wasm32-unknown-wasip1 -sdk "$sdk/WASI.sdk" \
    -resource-dir "$sdk/swift.xctoolchain/usr/lib/swift" \
    -parse-as-library -wmo -Osize -c \
    Sources/OpenZwift/Game/RoadLoad.swift Platforms/physics/Bridge.swift -o "$tmp/physics.o"
"$ld" --no-entry --strip-all --export=speed --export=meters "$tmp/physics.o" \
    "$sdk/WASI.sdk/lib/wasm32-wasip1/libc.a" -o "$tmp/physics.wasm"
node Platforms/physics/check.cjs "$tmp/physics.wasm"
mv "$tmp/physics.wasm" "$stage/physics.wasm"
echo "$stage/physics.wasm"
