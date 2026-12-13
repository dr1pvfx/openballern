#!/bin/bash
# A logical database snapshot and its exact, independently encrypted file set.
set -euo pipefail
umask 077
ulimit -c 0
export PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C
[[ $EUID == 0 ]] || { echo 'Run as root.' >&2; exit 1; }
cd /
exec 9>/run/openballern-backup.lock
flock -w 120 9 || { echo 'Another openballern backup is running.' >&2; exit 1; }
# Stay well inside the file collector's 24-hour orphan grace period.
timeout -k 1m 8h python3 -I - "$@" <<'PY'
import datetime as dt
import hashlib
import io
import os
from pathlib import Path
import pwd
import re
import secrets
import shutil
import stat
import subprocess as sp
import sys

root = Path("/var/backups/openballern/postgres")
files = "/var/lib/openballern-files"
recipient = Path("/etc/openballern/recovery.pub")
age = ["/opt/openballern/tools/age", "-r"]
pg = ["runuser", "-u", "postgres", "--", "env", "-i", "PATH=/usr/lib/postgresql/17/bin:/usr/bin:/bin",
      "LC_ALL=C", "PGCONNECT_TIMEOUT=8"]
database = ["-w", "-h", "/var/run/postgresql", "-p", "55432", "-U", "postgres", "-d", "openballern"]
stamp = "%Y%m%dT%H%M%SZ"
name = re.compile(r"[0-9]{8}T[0-9]{6}Z-[0-9a-f]{12}")
key = re.compile(r"v1/([0-9a-f]{2})/\1[0-9a-f]{62}")
uid = pwd.getpwnam("openballern_app").pw_uid
directory = os.O_DIRECTORY | os.O_NOFOLLOW | os.O_RDONLY


def require(ok, message):
    if not ok:
        raise RuntimeError(message)


def space(extra=0):
    v = os.statvfs(root)
    require(v.f_bavail * v.f_frsize >= (2 << 30) + extra and
            (not v.f_files or v.f_favail >= 1024), "insufficient backup space or inodes")


def sync_dir(path):
    fd = os.open(path, directory)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def write(path, data):
    with path.open("xb") as out:
        out.write(data)
        out.flush()
        os.fsync(out.fileno())


def database_snapshot(stage):
    # Keep the exported snapshot open until pg_dump has imported it. Fetch
    # only opaque references and hash inputs, never the attachment bodies.
    manifest = io.BytesIO()
    with sp.Popen(pg + ["psql", "-XqAt", "-v", "ON_ERROR_STOP=1"] + database,
                  stdin=sp.PIPE, stdout=sp.PIPE) as sql:
        sql.stdin.write(b"BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY;\nSELECT pg_export_snapshot();\n")
        sql.stdin.flush()
        snapshot = sql.stdout.readline().strip().decode("ascii")
        require(re.fullmatch(r"[A-Fa-f0-9-]+", snapshot), "cannot export PostgreSQL snapshot")
        command = pg + ["pg_dump", "-Fc", "-Z1", "--lock-wait-timeout=30s",
                        "--snapshot=" + snapshot] + database
        with sp.Popen(command, stdout=sp.PIPE) as dump, \
             sp.Popen(age, stdin=dump.stdout, stdout=sp.PIPE) as encrypted, \
             (stage / "database.dump.age").open("xb") as out:
            dump.stdout.close()
            while chunk := encrypted.stdout.read(1 << 20):
                space(len(chunk))
                out.write(chunk)
            require(dump.wait() == 0 and encrypted.wait() == 0 and out.tell() > 0,
                    "database dump or encryption failed")
            out.flush()
            os.fsync(out.fileno())
        sql.stdin.write(b"""
            COPY (SELECT k, account, lower(id), fmt FROM public.companion
                  CROSS JOIN LATERAL (VALUES (gpx_key,'gpx'),(fit_key,'fit'),(csv_key,'csv')) f(k,fmt)
                  WHERE k IS NOT NULL ORDER BY k COLLATE "C") TO STDOUT;
            COMMIT;
        """)
        sql.stdin.close()
        shutil.copyfileobj(sql.stdout, manifest)
        require(sql.wait() == 0, "could not read file references")
    manifest.seek(0)
    return manifest


def read_object(path, account, item, fmt):
    # Walk from the fixed root with no symlink traversal, even if an upload
    # directory is swapped while the backup is running.
    fd = os.open(files, directory)
    try:
        info = os.fstat(fd)
        require(info.st_uid == uid and not info.st_mode & 0o077, "unsafe file store permissions")
        for component in path.split("/"):
            flags = os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW if len(component) == 64 else directory
            child = os.open(component, flags, dir_fd=fd)
            os.close(fd)
            fd = child
            info = os.fstat(fd)
            require(info.st_uid == uid and not info.st_mode & 0o077, "unsafe attachment permissions")
        require(stat.S_ISREG(info.st_mode) and 0 < info.st_size <= 12 << 20, "invalid attachment")
        with os.fdopen(fd, "rb", closefd=False) as src:
            data = src.read((12 << 20) + 1)
    finally:
        os.close(fd)
    # Match objectKey in Server/files.go before reusing any ciphertext.
    h = hashlib.sha256(b"\0".join([b"openballern/v1", account, item, fmt, b""]))
    h.update(data)
    require(len(data) == info.st_size and h.hexdigest() == path[6:], "attachment integrity check failed")
    return data


def inventory(folder):
    sums = folder / "SHA256SUMS"
    require((folder / "COMPLETE").read_text() == digest(sums) + "  SHA256SUMS\n",
            "snapshot manifest is damaged")
    with sums.open() as stream:
        last = ""
        for n, line in enumerate(stream):
            checksum, path = line.rstrip("\n").split("  ", 1)
            require(re.fullmatch("[0-9a-f]{64}", checksum), "invalid checksum")
            if n < 2:
                require(path == ("RECIPIENT", "database.dump.age")[n], "missing snapshot header")
            else:
                require(path.endswith(".age") and key.fullmatch(path[:-4]) and path > last,
                        "invalid snapshot file inventory")
            last = path
            yield path, checksum
        require(last == "database.dump.age" or last.startswith("v1/"), "incomplete snapshot")


def verify(folder, fingerprint):
    start = dt.datetime.strptime(folder.name[:16], stamp).replace(tzinfo=dt.timezone.utc)
    require(0 <= (dt.datetime.now(dt.timezone.utc) - start).total_seconds() < 36 * 3600,
            "newest snapshot is stale or in the future")
    for path, checksum in inventory(folder):
        require(digest(folder / path) == checksum, "ciphertext checksum mismatch")
    require((folder / "RECIPIENT").read_bytes() == fingerprint, "backup uses a different recipient")
    print("Healthy encrypted snapshot", folder)


def backup(stage, previous, fingerprint):
    space()
    write(stage / "RECIPIENT", fingerprint)
    manifest = database_snapshot(stage)
    # A key rotation requires fresh encryption. Merge two sorted inventories
    # so the previous snapshot never has to be indexed in memory.
    old = iter(())
    if previous:
        try:
            candidate = inventory(previous)
            if next(candidate) == ("RECIPIENT", hashlib.sha256(fingerprint).hexdigest()):
                old = candidate
        except (OSError, ValueError, RuntimeError):
            print("Previous manifest damaged. Encrypting all objects again.", file=sys.stderr)
    prior = next(old, None)
    count = linked = total = 0
    (stage / "v1").mkdir()
    sums = stage / "SHA256SUMS"
    with sums.open("x") as index:
        for path in ("RECIPIENT", "database.dump.age"):
            print(digest(stage / path), path, sep="  ", file=index)
        for line in manifest:
            raw, account, item, fmt = line.rstrip(b"\n").split(b"\t")
            path = raw.decode("ascii")
            require(key.fullmatch(path) and fmt in (b"gpx", b"fit", b"csv"), "invalid object key")
            data = read_object(path, account, item, fmt)
            total += len(data)
            require(total <= 16 << 30, "attachment cap exceeded")
            path += ".age"
            out = stage / path
            out.parent.mkdir(exist_ok=True)
            while prior and prior[0] < path:
                prior = next(old, None)
            if prior and prior[0] == path and (previous / path).is_file() and digest(previous / path) == prior[1]:
                os.link(previous / path, out)
                checksum = prior[1]
                linked += 1
            else:
                space(len(data) + (1 << 20))
                with out.open("xb") as stream:
                    sp.run(age, input=data, stdout=stream, check=True)
                    require(stream.tell() > len(data), "incomplete encrypted object")
                    os.fsync(stream.fileno())
                checksum = digest(out)
            print(checksum, path, sep="  ", file=index)
            count += 1
            if count % 256 == 0:
                space()
        index.flush()
        os.fsync(index.fileno())
    for folder in (stage / "v1").iterdir():
        sync_dir(folder)
    sync_dir(stage / "v1")
    write(stage / "COMPLETE", (digest(sums) + "  SHA256SUMS\n").encode())
    sync_dir(stage)
    return count, linked


def main():
    require(sys.argv[1:] in ([], ["--check"]), "usage: backup-postgres.sh [--check]")
    info = recipient.lstat()
    require(stat.S_ISREG(info.st_mode) and info.st_uid == 0 and not info.st_mode & 0o022,
            "unsafe recovery recipient")
    public = recipient.read_bytes()
    require(re.fullmatch(rb"age1pq1[a-z0-9]+\n?", public), "expected one hybrid recovery recipient")
    # Pin a single validated public recipient for the whole run, even during rotation.
    age.append(public.strip().decode("ascii"))
    fingerprint = (hashlib.sha256(public.strip()).hexdigest() + "\n").encode()
    for folder in (root.parent, root):
        folder.mkdir(exist_ok=True)
        info = folder.lstat()
        require(stat.S_ISDIR(info.st_mode) and info.st_uid == 0 and not info.st_mode & 0o022,
                "unsafe backup directory")
        if stat.S_IMODE(info.st_mode) != 0o700:
            folder.chmod(0o700)
    copies = sorted((p for p in root.iterdir() if name.fullmatch(p.name)), reverse=True)
    if sys.argv[1:]:
        require(copies, "no completed backup")
        verify(copies[0], fingerprint)
        return
    # Under the exclusive lock no other writer can own a partial directory.
    for path in root.glob(".partial-*"):
        if name.fullmatch(path.name[9:]):
            shutil.rmtree(path)
    now = dt.datetime.now(dt.timezone.utc).strftime(stamp)
    require(not copies or now > copies[0].name[:16], "backup timestamp did not advance")
    final = root / (now + "-" + secrets.token_hex(6))
    stage = root / (".partial-" + final.name)
    stage.mkdir()
    try:
        count, linked = backup(stage, copies[0] if copies else None, fingerprint)
        stage.rename(final)
        sync_dir(root)
    finally:
        if stage.exists():
            shutil.rmtree(stage)
    # Keep the newest complete snapshot for each of the last three recorded
    # UTC dates. Older hard links can be released without touching new files.
    days = {now[:8]}
    for path in copies:
        if path.name[:8] not in days and len(days) < 3:
            days.add(path.name[:8])
            continue
        retiring = root / (".partial-" + path.name)
        path.rename(retiring)
        shutil.rmtree(retiring)
    sync_dir(root)
    print("Published", final, "objects", count, "reused", linked)


try:
    main()
except Exception as error:
    # Never include rider identifiers, object names or SQL results in logs.
    sys.exit("Backup failed: " + (str(error) if isinstance(error, RuntimeError) else type(error).__name__))
PY
