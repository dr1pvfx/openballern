#!/bin/bash
# Optional remote smoke check for a Windows OpenSSH host with cmd.exe and
# Ubuntu on WSL. Requires a preconfigured SSH alias and trusted host key.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# != 1 || ! $1 =~ ^[a-zA-Z0-9][a-zA-Z0-9_.-]*$ ]]; then
    echo "Usage: $0 <ssh-alias>" >&2
    exit 2
fi
if [[ -z ${OPENBALLERN_HEAVY_TICKET:-} ]]; then
    exec ./scripts/heavy -- ./scripts/ride-lab-box.sh "$@"
fi
host=$1
opts=(-o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=8 -o ClearAllForwardings=yes)
box() { ssh "${opts[@]}" "$host" "$1"; }
cd dist/ride-lab
win=ride-windows-amd64.exe
linux=ride-linux-amd64
test -s "$win" && test -s "$linux" || { echo 'Build both launchers first.' >&2; exit 1; }

# Only the two binaries leave this machine. Never transfer repository files,
# local configuration or a user's saved rides. Never reuse a previous path.
work="ride-lab-$(openssl rand -hex 12)"
box "mkdir $work"
cleanup() {
    box "if exist $work\\$win del $work\\$win & if exist $work\\$linux del $work\\$linux & rmdir $work" ||
        echo "Check temporary folder $work on the build host." >&2
}
trap cleanup EXIT
scp -q "${opts[@]}" "$win" "$linux" "$host:$work/"
echo 'Windows x64'
box "$work\\$win -check"
echo 'Linux x64 (WSL Ubuntu)'
box "wsl.exe -d Ubuntu --cd \"%CD%\\$work\" -- ./$linux -check"
