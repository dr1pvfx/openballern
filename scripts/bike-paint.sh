#!/bin/bash
# Match the 960 × 560 stock renders from scripts/bikes.swift.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swift build -j 4
bin=$(swift build --show-bin-path)
objects=()
while IFS= read -r obj; do
    if [[ "$obj" != */Application.swift.o ]]; then objects+=("$obj"); fi
done < "$bin/openballern.product/Objects.LinkFileList"
swiftc -O -parse-as-library -I "$bin/Modules" scripts/bike-paint.swift "${objects[@]}" -o "$work/bike-paint"
"$work/bike-paint" "$work"
for png in "$work"/paint-*.png; do
    cwebp -quiet -lossless -m 6 "$png" -o "Website/assets/$(basename "$png" .png).webp"
done
