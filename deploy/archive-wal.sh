#!/bin/bash
# Called as postgres. Publish a complete encrypted WAL file or ask PostgreSQL
# to retry. Never overwrite an earlier archive under the same name.
set -euo pipefail
umask 077
path=$1
name=$2
[[ $name =~ ^([A-F0-9]{24}([.][A-F0-9]{8}[.]backup)?|[A-F0-9]{8}[.]history)$ ]]
[[ $path == "pg_wal/$name" && -f $path ]]
dir=/var/lib/postgresql/openballern-wal
recipient=/opt/openballern/pg-tools/recovery.pub
[[ $(cat "$recipient") =~ ^age1pq1[a-z0-9]+$ ]]
digest=$(sha256sum "$path" | cut -d' ' -f1)
output="$dir/$name.$digest.age"
if [[ -s $output ]]; then exit 0; fi
if compgen -G "$dir/$name.*.age" | grep -Eq "/$name[.][0-9a-f]{64}[.]age$"; then exit 1; fi
temp=$(mktemp "$dir/.segment.XXXXXXXX")
trap 'unlink "$temp"' EXIT
gzip -1c "$path" | /opt/openballern/tools/age -r "$(cat "$recipient")" > "$temp"
test -s "$temp"
sync -d "$temp"
ln "$temp" "$output"
sync -f "$dir"
