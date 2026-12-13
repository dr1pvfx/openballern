#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -z ${OPENBALLERN_HEAVY_TICKET:-} ]]; then
    exec ./scripts/heavy -- ./scripts/bikes.sh "$@"
fi
dest="${1:-$PWD/dist/bikes}"
swift build -j "$OPENBALLERN_JOBS"
bin="$(swift build --show-bin-path)"
bash scripts/link-preview.sh "$bin" scripts/bikes.swift -o "$bin/bike-previews"
"$bin/bike-previews" "$dest" "${2:-}"
if [[ "${2:-}" = --motion ]]; then
    ffmpeg -y -loglevel error -framerate 30 -i "$dest/%04d.jpg" -frames:v 240 -c:v libx264 -threads "$OPENBALLERN_JOBS" -pix_fmt yuv420p -crf 18 -movflags +faststart "$dest/Pedaling.mp4"
elif [[ "${2:-}" = --studio-motion ]]; then
    ffmpeg -y -loglevel error -framerate 24 -i "$dest/%04d.jpg" -frames:v 432 -c:v libx264 -threads "$OPENBALLERN_JOBS" -pix_fmt yuv420p -crf 20 -movflags +faststart "$dest/Rider-Studio.mp4"
fi
