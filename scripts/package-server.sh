#!/bin/bash
# Cross-compile the Linux service. Optionally bundle an existing signed app.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -z ${OPENBALLERN_HEAVY_TICKET:-} ]]; then
    exec ./scripts/heavy -- ./scripts/package-server.sh "$@"
fi
arch=${GOARCH:-amd64}
case "$arch" in amd64|arm64) ;; *) echo 'Set GOARCH=amd64 or arm64' >&2; exit 2 ;; esac
out="$PWD/dist/openballern-linux-$arch.tar.gz"
mkdir -p dist
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
(cd Server && CGO_ENABLED=0 GOOS=linux GOARCH="$arch" go build -trimpath -buildvcs=false -ldflags="-s -w" -o "$stage/openballernd" .)
# For Linux packaging supply the pre-exported portable bundle from macOS.
ride=${OPENBALLERN_RIDE_BUNDLE:-}
if [[ -z $ride ]]; then
    scripts/ride-lab.sh web
    ride="$PWD/dist/ride-lab/web"
fi
install -d "$stage/Website/ride"
install -m 644 "$ride"/{index.html,ride.css,ride.js,scene.js,mark.svg,scene.gz,coast-{0..7}{0..9}.gz} "$stage/Website/ride/"
if grep -q 'data-physics' "$ride/index.html"; then
    install -m 644 "$ride/physics.wasm" "$stage/Website/ride/"
fi
install -d "$stage/Website/assets"
install -m 644 Website/{index.html,atlas.html,connections.html,companion.html,style.css,ride.js} "$stage/Website/"
install -m 644 Website/assets/* "$stage/Website/assets/"
python3 -B -m scripts.world_tiles.coverage "$stage/Website/assets/atlas.json"
if [[ -n ${OPENBALLERN_PUBLIC_ATLAS_INDEX:-} ]]; then
    install -m 644 "$OPENBALLERN_PUBLIC_ATLAS_INDEX" "$stage/Website/assets/previews.json"
fi
install -m 644 deploy/{Caddyfile,openballern.service,mail.conf,README.md} "$stage/"
install -m 755 deploy/{install,backup,backup-postgres,archive-wal,base-backup,postgres-init}.sh "$stage/"
install -m 644 deploy/{postgres.conf,postgres-grants.sql,openballern-postgres.service,openballern-{physical,backup}.{service,timer},POSTGRES-RECOVERY.md,POSTGRES.md} "$stage/"
install -d "$stage/voice"
install -m 644 deploy/voice/{Caddyfile,README.md,openballern-voice.service,voice.conf} "$stage/voice/"
install -m 755 deploy/voice/configure.sh "$stage/voice/"
if [[ -n ${1:-} ]]; then
    install -m 644 "$1" "$stage/Website/openballern-macOS-arm64.zip"
fi
if [[ $(tar --version) == *bsdtar* ]]; then
    owners=(--uid 0 --gid 0 --numeric-owner)
else
    owners=(--owner=0 --group=0 --numeric-owner)
fi
COPYFILE_DISABLE=1 tar "${owners[@]}" -czf "$out" -C "$stage" openballernd Website Caddyfile openballern.service mail.conf install.sh backup.sh README.md \
    openballern-postgres.service postgres.conf postgres-grants.sql postgres-init.sh archive-wal.sh base-backup.sh \
    backup-postgres.sh openballern-{physical,backup}.{service,timer} POSTGRES-RECOVERY.md POSTGRES.md voice
echo "$out"
