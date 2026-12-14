#!/bin/bash
# Loopback-only per-login development service on macOS.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "${1:-}" == start && -z ${OPENBALLERN_HEAVY_TICKET:-} ]]; then
    exec ./scripts/heavy -- ./scripts/server.sh "$@"
fi
umask 077
label="local.openballern.multiplayer"
root="$HOME/Library/Application Support/openballern/Server"
log="$root/server.log"
address="127.0.0.1:8787"
case "${1:-status}" in
  stop)
    launchctl remove "$label"
    exit 0 ;;
  status)
    launchctl list "$label" | grep -E '"PID"|"LastExitStatus"'
    exec curl --noproxy '*' -fsS --max-time 4 "http://$address/health" ;;
  start) ;;
  *) echo "Usage: $0 start|stop|status" >&2; exit 2 ;;
esac
if launchctl list "$label" >/dev/null 2>&1; then
    echo "Server already loaded. Use $0 stop before rebuilding." >&2
    exit 1
fi
if curl --noproxy '*' -s --max-time 2 -o /dev/null "http://$address/health"; then
    echo 'Port 8787 is already in use.' >&2
    exit 1
fi
mkdir -p "$root" dist
(cd Server && CGO_ENABLED=0 go build -trimpath -buildvcs=false -o ../dist/openballernd .)
install -m 700 dist/openballernd "$root/openballernd"
launchctl submit -l "$label" -o "$log" -e "$log" -- "$root/openballernd" -listen "$address" -db "$root/global.sqlite" -site "$PWD/Website"
for i in {1..25}; do
    if curl --noproxy '*' -fs --max-time 1 "http://$address/health"; then
        echo "Game server available on http://$address"
        exit 0
    fi
    sleep 0.4
done
tail -6 "$log" >&2
exit 1
