#!/bin/bash
# Dedicated cluster only. A complete daily physical backup plus archived
# WAL permits database recovery between scheduled logical snapshots.
set -euo pipefail
umask 077
base=/var/backups/openballern/physical
wal=/var/lib/postgresql/openballern-wal
recipient=/opt/openballern/pg-tools/recovery.pub
[[ $(cat "$recipient") =~ ^age1pq1[a-z0-9]+$ ]]
install -d -m700 "$base"
exec 9>/run/openballern-physical.lock
flock -n 9
[[ $(df -B1 --output=avail "$base" | tail -1) -gt 8589934592 ]]
temp=$(mktemp "$base/.base.XXXXXXXX")
trap 'if [[ -e $temp ]]; then unlink "$temp"; fi' EXIT
started=$(date +%s)
runuser -u postgres -- /usr/lib/postgresql/17/bin/pg_basebackup -h /var/run/postgresql -p 55432 -w \
  -D - -Ft -X fetch --no-manifest --checkpoint=fast |
  gzip -1 | /opt/openballern/tools/age -r "$(cat "$recipient")" > "$temp"
test -s "$temp"
sync -d "$temp"
mv "$temp" "$base/$started.tar.gz.age"
sync -f "$base"
# Keep the latest three complete physical backups and all WAL since the
# oldest retained start (plus a day of overlap). Prune only after success.
python3 - "$base" "$wal" <<'PY'
import pathlib, re, sys, time
base, wal = map(pathlib.Path, sys.argv[1:])
files = sorted(p for p in base.glob('*.tar.gz.age') if re.fullmatch(r'[0-9]{10}\.tar\.gz\.age', p.name))
if len(files) >= 3:
    cutoff = min(int(files[-3].name[:10]) - 86400, time.time() - 3*86400)
    for p in files[:-3]:
        if p.stat().st_mtime < time.time() - 2*86400:
            p.unlink()
    for p in wal.glob('*.age'):
        if re.fullmatch(r'[A-F0-9]{24}(?:\.[A-F0-9]{8}\.backup)?\.[0-9a-f]{64}\.age',p.name) and p.stat().st_mtime < cutoff:
            p.unlink()
PY
