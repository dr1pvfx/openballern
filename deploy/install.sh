#!/bin/bash
# Run from a trusted release archive on Linux. Caddy is managed separately.
set -euo pipefail
cd "$(dirname "$0")"
[[ $(id -u) == 0 ]] || { echo "Run the installer as root." >&2; exit 1; }
umask 022
base=/opt/openballern
unit=/etc/systemd/system/openballern.service
previous=$(readlink "$base/current" || true)
if [[ -n $previous ]]; then
    [[ "$previous" == "$base"/releases/* && -f "$previous/openballern.service" ]] || exit 1
elif [[ -e "$unit" || -e "$base/current" ]] || ss -H -ltn 'sport = :8787' | grep -q .; then
    echo 'Existing service or listener on 8787. Check before installing.' >&2
    exit 1
fi
install -d -m 755 "$base" "$base/releases"
release=$(mktemp -d "$base/releases/$(date -u +%Y%m%d-%H%M%S)-XXXXXX")
install -m 755 openballernd "$release/"
install -m 644 openballern.service Caddyfile "$release/"
install -d -m 755 "$release/Website/assets"
install -m 644 Website/{index.html,connections.html,style.css,ride.js} "$release/Website/"
install -m 644 Website/assets/* "$release/Website/assets/"
if [[ -f Website/openballern-macOS-arm64.zip ]]; then
    install -m 644 Website/openballern-macOS-arm64.zip "$release/Website/"
fi
chmod 755 "$release"
select_release() {
    ln -s "$1" "$base/.next-$$"
    mv -Tf "$base/.next-$$" "$base/current"
    install -m 644 "$1/openballern.service" "$unit"
    systemctl daemon-reload
}
rollback() {
    trap - ERR
    echo "Installation failed. Check journalctl -u openballern." >&2
    if [[ -n "$previous" ]]; then
        select_release "$previous"
        systemctl restart openballern
    else
        systemctl disable --now openballern || true
        rm -f "$unit" "$base/current"
        systemctl daemon-reload
    fi
    exit 1
}
trap rollback ERR
set -E
select_release "$release"
systemctl enable openballern
systemctl restart openballern
for attempt in {1..15}; do
    if systemctl is-active --quiet openballern && curl --noproxy '*' -fs --max-time 2 http://127.0.0.1:8787/health | grep -q '"ok":true'; then
        echo "Healthy release in $release"
        exit 0
    fi
    sleep 1
done
rollback
