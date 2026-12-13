# Rider library recovery on Debian 13

Use one logical snapshot to recover the complete rider library. It contains a PostgreSQL 17 dump and exactly the immutable objects referenced by the same transaction. The separate physical base backups and archived WAL can recover the **database** between snapshots. WAL does not contain the external GPX, FIT and CSV objects. A recovery at another instant is complete only if the matching file versions are also available and pass verification.

## Install and monitor

The installer should put `backup-postgres.sh` in each release at mode 0755, with `/opt/openballern/current` pointing to the active release. Install the two units from the trusted package as root. The backup needs Python 3.11 or newer, the PostgreSQL 17 clients, util-linux and the existing hybrid-capable `/opt/openballern/tools/age`. Use the same single root-controlled public recipient in `/etc/openballern/recovery.pub` as for encrypted SQLite backups. Keep its private identity off the VPS.

```bash
set -euo pipefail
install -m 0644 openballern-backup.service openballern-backup.timer /etc/systemd/system/
systemctl daemon-reload
systemctl enable --now openballern-backup.timer
systemctl start openballern-backup.service
/opt/openballern/current/backup-postgres.sh --check
```

Run `/opt/openballern/current/backup-postgres.sh` as root before upgrading an active PostgreSQL release. It shares `/run/openballern-backup.lock` with the timer and waits up to two minutes for another writer. Defer the deployment on any failure. A first migration from SQLite still needs the old source backup and a final write freeze. Perform the first PostgreSQL snapshot after the import, file backfill and verification.

- The timer runs daily between 01:15 and 01:30 UTC and catches missed runs after boot. Check `systemctl status openballern-backup.timer` and `journalctl -u openballern-backup.service`. Alert on service failure or a nonzero `--check`. That check reads every ciphertext, validates checksums and the current recipient fingerprint, and requires a snapshot less than 36 hours old. Only a restore drill tests decryption.
- `/var/backups/openballern/postgres/` contains root-only timestamped directories. Each contains `database.dump.age`, `v1/xx/<digest>.age` for referenced files, the recipient fingerprint, `SHA256SUMS` and `COMPLETE`. Only use published directories. A failed run leaves the previous snapshot available. The next writer cleans abandoned `.partial-` directories while holding the lock.
- The script keeps the newest success on each of the latest three UTC dates. Another successful run on the same day replaces that day's local recovery point. Copy each required snapshot off-host before it rotates. Hold a shared lock on `/run/openballern-backup.lock` during a local copy or take a separate hard-linked copy under that lock before a long transfer. Protect the entire snapshot and verify checksums at the destination. Hard links share disk damage and do not provide independent redundancy.
- The backup runs a single `pg_dump -Fc -Z1` under local peer authentication on port 55432. An [exported PostgreSQL snapshot](https://www.postgresql.org/docs/17/app-pgdump.html) keeps the dump and file list consistent. The script ends the transaction before copying files. It checks each object's rider, activity, format and content hash, and hard-links matching ciphertext from the previous snapshot only for the same recipient. The eight-hour timeout is below the collector's 24-hour grace period.
- The 16 GiB global limit covers original file payloads. Allow room for one full encrypted copy, changed or deleted objects retained across snapshots, per-file overhead, database dumps, physical backups, WAL and staging. Recipient rotation forces a new full encrypted copy. The script stops at a 2 GiB free-space or 1,024 inode reserve on the backup filesystem. Monitor actual disk usage and inodes independently. Each run reads the full live set and checks reused ciphertext. A very large number of tiny files can dominate runtime and memory. Monitor run duration and the unit's 512 MiB limit as the store grows.

## Restore drill

On a trusted, isolated recovery machine, use a copy of the snapshot, the matching trusted release archive, the offline identity and an empty Debian 13 PostgreSQL 17 recovery environment. Provision the `openballern_owner` and `openballern_app` roles and matching Linux users as in `postgres-init.sh`. Use the same UTF-8 database encoding, C locale and peer-only socket settings. Never run cluster initialization over an existing cluster. The following commands run as root from the release directory in one Bash session. Substitute the three paths. Keep the recovered files on private encrypted storage. Leave outgoing mail and the web listener disabled throughout the drill.

```bash
set -euo pipefail
umask 077
ulimit -c 0
snapshot=/recovery/selected-snapshot
identity=/secure/offline-recovery-identity
age=/opt/openballern/tools/age
release=$PWD
db=openballern_recovery
(
    cd "$snapshot"
    sha256sum --strict --status -c COMPLETE
    sha256sum --strict --status -c SHA256SUMS
)
postgres_client() {
    local tool=$1
    shift
    runuser -u postgres -- "/usr/lib/postgresql/17/bin/$tool" \
        -h /var/run/postgresql -p 55432 -w "$@"
}
postgres_client createdb --template=template0 --owner=openballern_owner \
    --encoding=UTF8 --locale=C "$db"
"$age" -d -i "$identity" "$snapshot/database.dump.age" |
    postgres_client pg_restore --single-transaction --no-owner --no-acl \
        --role=openballern_owner --dbname="$db"
postgres_client psql -X -v ON_ERROR_STOP=1 -d "$db" -f - < "$release/postgres-grants.sql"
postgres_client psql -X -v ON_ERROR_STOP=1 -d "$db" <<'SQL'
BEGIN;
DELETE FROM auth_challenges;
DELETE FROM sessions;
COMMIT;
ANALYZE;
SQL
```

The [single-transaction restore](https://www.postgresql.org/docs/17/app-pgrestore.html) rebuilds the schema and data under the owner role. The grants file restores runtime permissions. Removing old sessions and verification challenges prevents a restored database from reviving revoked access. Review any account or password changes made after the snapshot before enabling access. At any failure leave the service stopped and retry in a fresh database and directory.

```bash
restored=$(mktemp -d /var/lib/openballern-recovery.XXXXXXXX)
mkdir "$restored/v1"
while read -r checksum object; do
    case "$object" in RECIPIENT|database.dump.age) continue ;; esac
    [[ "$object" =~ ^v1/[a-f0-9]{2}/[a-f0-9]{64}\.age$ ]]
    destination="$restored/${object%.age}"
    mkdir -p "$(dirname "$destination")"
    "$age" -d -i "$identity" "$snapshot/$object" > "$destination"
done < "$snapshot/SHA256SUMS"
chown -R openballern_app:openballern_app "$restored"
runuser -u openballern_app -- "$release/openballernd" \
    -postgres -pg-role openballern_app -pg-database "$db" -pg-port 55432 \
    -files "$restored" -verify-files
```

The executable must be accessible to `openballern_app`. For an archive extracted inside a private directory, install only its binary in a trusted, traversable executable directory first and point the verification command there. The verifier takes an exclusive lock on its file root, checks all references and validates file sizes and hashes against rider metadata. It exits without serving requests. Use only a fresh directory, even when testing a backup with zero files.

Record the snapshot timestamp, row counts, verification result and elapsed time. Repeat after key changes, schema migrations and periodically during normal operations. For an actual cutover, pause writes, preserve the current database and files, and transfer the verified pair securely to the replacement system. Keep the recovery key on the recovery machine. Stop both the service and backup jobs before switching the pair together, then verify the restored pair again at the configured production paths. Check the service on loopback and confirm account access and a representative authenticated download before admitting public traffic. Resume both backup schedules and take a new encrypted snapshot.
