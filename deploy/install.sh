#!/bin/bash
# Run from a trusted release archive on Linux. Caddy is managed separately.
set -euo pipefail
cd "$(dirname "$0")"
[[ $(id -u) == 0 ]] || { echo "Run the installer as root." >&2; exit 1; }
umask 022
exec 9>/run/openballern-install.lock
flock -n 9 || { echo "Another rollout is running." >&2; exit 1; }

base=/opt/openballern
unit=/etc/systemd/system/openballern.service
previous=$(readlink "$base/current" || true)
if [[ -n $previous ]]; then
    [[ -z ${EXPECTED_RELEASE:-} || $previous == "$EXPECTED_RELEASE" ]] || { echo 'Live release changed. Recheck before updating.' >&2; exit 1; }
    [[ "$previous" == "$base"/releases/* && -f "$previous/openballern.service" ]] || exit 1
    cmp -s "$unit" "$previous/openballern.service" || { echo "Local unit changes require review." >&2; exit 1; }
    systemctl is-active --quiet openballern
    # A PostgreSQL host can still have a retired SQLite database.
    grep -q '^ExecStart=.* -db /var/lib/openballern/global.sqlite ' "$unit" || { echo "This build requires a SQLite service." >&2; exit 1; }
    test -s /var/lib/openballern/global.sqlite
elif [[ -e "$unit" || -e "$base/current" ]] || ss -H -ltn 'sport = :8787' | grep -q .; then
    echo 'Existing service or listener on 8787. Check before installing.' >&2
    exit 1
fi
install -d -m 755 "$base" "$base/releases"
release=$(mktemp -d "$base/releases/$(date -u +%Y%m%d-%H%M%S)-XXXXXX")
install -m 755 openballernd "$release/"
install -m 644 openballern.service Caddyfile "$release/"
install -m 755 backup.sh "$release/"
dropin=$unit.d/40-mail.conf
if [[ -f $dropin ]]; then
    [[ -n $previous ]] && cmp -s "$dropin" "$previous/mail.conf" || { echo "Local mail drop-in requires review." >&2; exit 1; }
fi
if [[ -e /etc/openballern/mail.identity.cred || -e /etc/openballern/mail.age || -e $dropin ]]; then
    for secret in /etc/openballern/{mail.identity.cred,mail.age}; do
        [[ -s $secret && ! -L $secret && $(stat -c '%u:%a' "$secret") == 0:600 ]] || exit 1
    done
    install -m 644 mail.conf "$release/"
fi
install -d -m 755 "$release/Website/assets"
install -m 644 Website/{index.html,connections.html,companion.html,style.css,ride.js} "$release/Website/"
install -m 644 Website/assets/* "$release/Website/assets/"
if [[ -f Website/openballern-macOS-arm64.zip ]]; then
    install -m 644 Website/openballern-macOS-arm64.zip "$release/Website/"
fi
chmod 755 "$release"
select_release() {
    ln -s "$1" "$base/.next-$$"
    mv -Tf "$base/.next-$$" "$base/current"
    install -m 644 "$1/openballern.service" "$unit"
    if [[ -f $1/mail.conf ]]; then
        install -D -m 644 "$1/mail.conf" "$dropin"
    else
        rm -f "$dropin"
    fi
    systemctl daemon-reload
}
rollback() {
    trap - ERR HUP INT TERM
    echo "Installation failed. Check journalctl -u openballern." >&2
    if [[ -n "$previous" ]]; then
        select_release "$previous"
        systemctl restart openballern
    else
        systemctl disable --now openballern || true
        rm -f "$unit" "$base/current" "$dropin"
        systemctl daemon-reload
    fi
    exit 1
}
if [[ -n $previous ]]; then
    ./backup.sh
    curl --noproxy '*' -fsS --max-time 3 http://127.0.0.1:8787/health |
        python3 -c 'import json,sys; h=json.load(sys.stdin); sys.exit(0 if h.get("ok") and h.get("online")==0 else "Active riders or unhealthy service. Update deferred.")'
fi
trap rollback ERR HUP INT TERM
set -E
select_release "$release"
systemctl enable openballern
systemctl restart openballern
for attempt in {1..15}; do
    if systemctl is-active --quiet openballern &&
        curl --noproxy '*' -fs --max-time 2 http://127.0.0.1:8787/signup -o /dev/null &&
        curl --noproxy '*' -fs --max-time 2 http://127.0.0.1:8787/v1/session | grep -q '"guest":true' &&
        curl --noproxy '*' -fs --max-time 2 http://127.0.0.1:8787/health | grep -q '"ok":true'; then
        echo "Healthy release in $release"
        exit 0
    fi
    sleep 1
done
rollback
