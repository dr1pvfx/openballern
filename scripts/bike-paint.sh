#!/bin/bash
# Render the companion's colour layers at the same size as scripts/bikes.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -z ${OPENBALLERN_HEAVY_TICKET:-} ]]; then
    exec ./scripts/heavy -- ./scripts/bike-paint.sh "$@"
fi
dest="${1:-$PWD/dist/bike-paint}"
mkdir -p "$dest"
swift build -j "$OPENBALLERN_JOBS"
bin="$(swift build --show-bin-path)"
bash scripts/link-preview.sh "$bin" scripts/bike-paint.swift -o "$bin/bike-paint"
"$bin/bike-paint" "$dest"
