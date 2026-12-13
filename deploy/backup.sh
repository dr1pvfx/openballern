#!/bin/bash
# Export a consistent live snapshot without a persistent plaintext copy.
set -euo pipefail
umask 077
recipient=/etc/openballern/recovery.pub
db=/var/lib/openballern/global.sqlite
target=/var/backups/openballern
[[ $(id -u) == 0 && -s $db && -s $recipient ]]
# Never add a weaker recipient alongside the recovery identity.
[[ $(wc -l < "$recipient") -eq 1 && $(cat "$recipient") =~ ^age1pq1[a-z0-9]+$ ]]
[[ $(stat --file-system --format=%T /run) == tmpfs ]]
install -d -m 700 "$target"
temp=$(mktemp -d /run/openballern-backup.XXXXXXXX)
snapshot=$(mktemp "$target/$(date -u +%Y%m%dT%H%M%SZ).XXXXXXXX")
trap 'rm -f "$temp"/db{,-wal,-shm,-journal} "$snapshot"; rmdir "$temp"' EXIT
python3 - "$db" "$temp/db" <<'PY'
import sqlite3, sys
from contextlib import closing
with closing(sqlite3.connect("file:" + sys.argv[1] + "?mode=ro", uri=True)) as src, closing(sqlite3.connect(sys.argv[2])) as dest:
    src.backup(dest)
    if dest.execute("PRAGMA integrity_check").fetchall() != [("ok",)] or dest.execute("PRAGMA foreign_key_check").fetchone():
        sys.exit("SQLite snapshot failed validation")
    if dest.execute("PRAGMA journal_mode=DELETE").fetchone() != ("delete",):
        sys.exit("SQLite snapshot is not self-contained")
PY
"${AGE_BIN:-age}" -R "$recipient" "$temp/db" > "$snapshot"
test -s "$snapshot"
mv "$snapshot" "$snapshot.sqlite.age"
echo "Verified SQLite snapshot encrypted at $snapshot.sqlite.age"
