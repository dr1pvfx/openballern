#!/bin/bash
# One-time provisioning for a dedicated Debian PostgreSQL 17 cluster.
set -euo pipefail
cd "$(dirname "$0")"
[[ $(id -u) == 0 ]]
[[ ! -e /etc/postgresql/17/openballern && ! -e /var/lib/postgresql/openballern-wal ]]
[[ -x /opt/openballern/tools/age && -s /etc/openballern/recovery.pub ]]
[[ $(cat /etc/openballern/recovery.pub) =~ ^age1pq1[a-z0-9]+$ ]]
for role in openballern_owner openballern_app; do
    if getent passwd "$role" >/dev/null; then echo "User already exists: $role" >&2; exit 1; fi
done
install -d -m755 /opt/openballern/pg-tools
install -m755 archive-wal.sh base-backup.sh /opt/openballern/pg-tools/
install -m644 /etc/openballern/recovery.pub /opt/openballern/pg-tools/
install -d -o postgres -g postgres -m700 /var/lib/postgresql/openballern-wal
for role in openballern_owner openballern_app; do
    useradd --system --user-group --home-dir /nonexistent --shell /usr/sbin/nologin "$role"
done
install -d -o openballern_app -g openballern_app -m700 /var/lib/openballern-files
pg_createcluster --locale=C --encoding=UTF8 --port=55432 17 openballern -- --data-checksums --auth-local=peer --auth-host=reject
cfg=/etc/postgresql/17/openballern
install -m644 postgres.conf "$cfg/conf.d/openballern.conf"
cat > "$cfg/pg_hba.conf" <<'HBA'
local   replication   postgres           peer
local   all           postgres           peer
local   all           openballern_owner  peer
local   all           openballern_app    peer
local   all           all                reject
HBA
systemctl enable --now postgresql@17-openballern
runuser -u postgres -- psql -X -w -v ON_ERROR_STOP=1 -p 55432 -d postgres <<'SQL'
CREATE ROLE openballern_owner LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION;
CREATE ROLE openballern_app LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION CONNECTION LIMIT 12;
ALTER ROLE openballern_app SET statement_timeout = '15s';
ALTER ROLE openballern_app SET idle_in_transaction_session_timeout = '30s';
ALTER ROLE openballern_app SET lock_timeout = '5s';
ALTER ROLE openballern_app SET search_path = public;
ALTER ROLE openballern_owner SET search_path = public;
REVOKE CONNECT ON DATABASE postgres, template1 FROM PUBLIC;
CREATE DATABASE openballern OWNER openballern_owner TEMPLATE template0;
SQL
runuser -u postgres -- psql -X -w -v ON_ERROR_STOP=1 -p 55432 -d openballern -f - < postgres-grants.sql
install -m644 openballern-physical.{service,timer} /etc/systemd/system/
systemctl daemon-reload
