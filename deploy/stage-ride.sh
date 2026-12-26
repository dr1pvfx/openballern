#!/bin/bash
# Keep the offline embed, server archive and production site on the same
# explicit file list. Never glob private or obsolete files into a package.
set -euo pipefail
src=$1
dest=$2
install -d -m 755 "$dest"
install -m 644 "$src"/{index.html,ride.css,mark.svg,rides.json} \
    "$src"/{ride,scene,session,setup,bike,room,activity,account,library,routes,media,livekit,trainer,garage,fitting,click,studio}.js \
    "$src"/{Nikolausfahrt,Hausrunde,Deichrundfahrt,Sonntagsrunde50,Sonntagsrunde100,Hamburg}.gpx \
    "$src"/world-{0..185}.gz "$src"/road-300{0..3}.gz "$src"/rider.gz "$src"/{bike,parts,style}-{0{0..9},1{0..3}}.gz "$src"/fit-{1..4}-{0{0..9},1{0..3}}.gz \
    "$dest/"
# Batch explicit ranges to stay under the host's argument size limit.
for prefix in "" 1 2; do
    install -m 644 "$src"/road-"$prefix"{0..9}{0..9}{0..9}.gz "$dest/"
done
if grep -q 'data-physics' "$src/index.html"; then
    install -m 644 "$src/physics.wasm" "$dest/"
fi
