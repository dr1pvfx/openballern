#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
dest="${1:-/tmp/openballern-bikes}"
swift build -j 4
bin="$(swift build --show-bin-path)"
objects=()
while IFS= read -r obj; do
    if [[ "$obj" != */Application.swift.o ]]; then objects+=("$obj"); fi
done < "$bin/openballern.product/Objects.LinkFileList"
swiftc -parse-as-library -I "$bin/Modules" scripts/bikes.swift "${objects[@]}" -o "$bin/bike-previews"
"$bin/bike-previews" "$dest" "${2:-}"
if [[ "${2:-}" = --motion ]]; then
    ffmpeg -y -loglevel error -framerate 30 -i "$dest/%04d.jpg" -frames:v 240 -c:v libx264 -pix_fmt yuv420p -crf 18 -movflags +faststart "$dest/Pedaling.mp4"
fi
