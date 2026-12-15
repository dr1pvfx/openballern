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
backend=sqlite
switch=0
gate=/run/openballern-cutover
[[ ! -e $gate ]] || { echo "An unfinished database switch requires inspection." >&2; exit 1; }
previous=$(readlink "$base/current" || true)
if [[ -n $previous ]]; then
    [[ -z ${EXPECTED_RELEASE:-} || $previous == "$EXPECTED_RELEASE" ]] || { echo 'Live release changed. Recheck before updating.' >&2; exit 1; }
    [[ "$previous" == "$base"/releases/* && -f "$previous/openballern.service" ]] || exit 1
    cmp -s "$unit" "$previous/openballern.service" || { echo "Local unit changes require review." >&2; exit 1; }
    systemctl is-active --quiet openballern
    if grep -q '^ExecStart=.* -postgres ' "$unit"; then
        backend=postgres
    else
        grep -q '^ExecStart=.* -db /var/lib/openballern/global.sqlite ' "$unit"
        test -s /var/lib/openballern/global.sqlite
        if [[ ${MIGRATE_POSTGRES:-0} == 1 ]]; then switch=1; fi
    fi
elif [[ -e "$unit" || -e "$base/current" ]] || ss -H -ltn 'sport = :8787' | grep -q .; then
    echo 'Existing service or listener on 8787. Check before installing.' >&2
    exit 1
fi
install -d -m 755 "$base" "$base/releases"
release=$(mktemp -d "$base/releases/$(date -u +%Y%m%d-%H%M%S)-XXXXXX")
install -m 755 openballernd "$release/"
install -m 644 openballern.service Caddyfile "$release/"
if [[ $backend == postgres || $switch == 1 || ( -z $previous && ${MIGRATE_POSTGRES:-0} == 1 ) ]]; then
    target=postgres
    systemctl is-active --quiet postgresql@17-openballern
    test -x /opt/openballern/tools/age
    install -m 644 openballern-postgres.service "$release/openballern.service"
    install -m 755 backup-postgres.sh "$release/backup-postgres.sh"
    install -m 644 openballern-backup.{service,timer} "$release/"
else
    target=sqlite
    install -m 755 backup.sh "$release/"
fi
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
install -d -m 755 "$release/Website/ride"
install -m 644 Website/ride/{index.html,ride.css,ride.js,scene.js,mark.svg,scene.gz,coast-{0..7}{0..9}.gz} "$release/Website/ride/"
if grep -q 'data-physics' Website/ride/index.html; then
    install -m 644 Website/ride/physics.wasm "$release/Website/ride/"
fi
install -d -m 755 "$release/Website/assets"
install -m 644 Website/{index.html,atlas.html,connections.html,companion.html,style.css,ride.js} "$release/Website/"
install -m 644 Website/assets/* "$release/Website/assets/"
# Keep the operator's published coverage across unrelated site updates.
if [[ ! -f Website/assets/previews.json && -n $previous && -f $previous/Website/assets/previews.json ]]; then
    install -m 644 "$previous/Website/assets/previews.json" "$release/Website/assets/"
fi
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
    if [[ $switch == 1 && -e $gate ]]; then
        # The candidate can have no accepted writes while the gate exists.
        systemctl stop openballern
        unlink "$gate"
    fi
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
    if [[ $backend == postgres ]]; then
        "$previous/backup-postgres.sh"
    else
        ./backup.sh
    fi
    curl --noproxy '*' -fsS --max-time 3 http://127.0.0.1:8787/health |
        python3 -c 'import json,sys; h=json.load(sys.stdin); sys.exit(0 if h.get("ok") and h.get("online")==0 else "Active riders or unhealthy service. Update deferred.")'
fi
if [[ $target == postgres ]]; then
    # Migrations must remain additive and compatible with the previous binary.
    runuser -u openballern_owner -- "$release/openballernd" -postgres -pg-role openballern_owner -migrate
    runuser -u postgres -- psql -X -w -v ON_ERROR_STOP=1 -p 55432 -d openballern -f - < postgres-grants.sql
fi
trap rollback ERR HUP INT TERM
set -E
if [[ $switch == 1 ]]; then
    install -m644 /dev/null "$gate"
    systemctl stop openballern
    # Take the final consistent copy only after draining all active requests.
    ./backup.sh
    handoff=$(mktemp -d /run/openballern-import.XXXXXXXX)
    trap 'rm -f "$handoff"/source.db{,-wal,-shm,-journal}; rmdir "$handoff"' EXIT
    python3 - "$handoff/source.db" <<'PYTHON'
import sqlite3,sys
source=sqlite3.connect("file:/var/lib/openballern/global.sqlite?mode=ro",uri=True)
dest=sqlite3.connect(sys.argv[1])
source.backup(dest)
dest.execute("pragma journal_mode=delete")
dest.close()
PYTHON
    chmod 600 "$handoff/source.db"
    chown openballern_app:openballern_app "$handoff/source.db" "$handoff"
    runuser -u openballern_app -- "$release/openballernd" -postgres -files /var/lib/openballern-files \
        -import-sqlite "$handoff/source.db" -backfill-files -verify-files
fi
select_release "$release"
systemctl enable openballern
systemctl restart openballern
for attempt in {1..15}; do
    if systemctl is-active --quiet openballern &&
        curl --noproxy '*' -fs --max-time 2 http://127.0.0.1:8787/signup -o /dev/null &&
        curl --noproxy '*' -fs --max-time 2 http://127.0.0.1:8787/v1/session | grep -q '"guest":true' &&
        curl --noproxy '*' -fs --max-time 2 http://127.0.0.1:8787/health | grep -q '"ok":true'; then
        if [[ $switch == 1 ]]; then
            [[ $(curl --noproxy '*' -sS -o /dev/null --max-time 3 -w '%{http_code}' -X POST http://127.0.0.1:8787/v1/login) == 503 ]] || rollback
            "$release/backup-postgres.sh"
        fi
        if [[ $target == postgres ]]; then
            install -m644 "$release"/openballern-backup.{service,timer} /etc/systemd/system/
            systemctl daemon-reload
            systemctl enable --now openballern-backup.timer openballern-physical.timer
        fi
        # Once the gate is removed, never automatically fall back to stale SQLite.
        trap - ERR HUP INT TERM
        if [[ $switch == 1 ]]; then unlink "$gate"; fi
        echo "Healthy $target release in $release"
        exit 0
    fi
    sleep 1
done
rollback
