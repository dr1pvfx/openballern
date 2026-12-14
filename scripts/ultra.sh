#!/bin/bash
# Mac developer workflow. All output stays local to this checkout.
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-build}" in
    build|check|capture|assets|run) action=${1:-build} ;;
    *) echo "Usage: $0 [build|check|capture|assets|run [--normal|--ultra]]" >&2; exit 2 ;;
esac
if (( $# > 1 )); then
    [[ $# == 2 && $action == run && ( $2 == --normal || $2 == --ultra ) ]] || exit 2
fi
if [[ -z ${OPENBALLERN_HEAVY_TICKET:-} ]]; then
    exec ./scripts/heavy -- ./scripts/ultra.sh "$@"
fi
engine="${UE_ROOT:-/Users/Shared/Epic Games/UE_5.9}/Engine"
project="$PWD/Platforms/Ultra/BallernUltra.uproject"
editor="$engine/Binaries/Mac/UnrealEditor.app/Contents/MacOS/UnrealEditor"
build="$engine/Build/BatchFiles/Mac/Build.sh"
if [[ ! -x "$editor" || ! -f "$build" ]]; then
    echo "Install Unreal Engine 5.9 for Mac or set UE_ROOT to its directory above Engine." >&2
    exit 1
fi
if [[ -n ${OPENBALLERN_ULTRA_CACHE:-} ]]; then
    [[ $OPENBALLERN_ULTRA_CACHE == /* && -w $OPENBALLERN_ULTRA_CACHE && -d $OPENBALLERN_ULTRA_CACHE ]] || {
        echo "OPENBALLERN_ULTRA_CACHE must point to an existing writable directory." >&2
        exit 1
    }
fi
/bin/bash "$build" BallernUltraEditor Mac Development -Project="$project" \
    -MaxParallelActions="$OPENBALLERN_JOBS" -NoHotReloadFromIDE -architecture=arm64
export OPENBALLERN_ULTRA_PROJECT="$project" OPENBALLERN_ULTRA_EDITOR="$editor"
if [[ $action == assets ]]; then
    export OPENBALLERN_ULTRA_ASSETS="${OPENBALLERN_ULTRA_ASSETS:-$PWD/Platforms/Ultra/DerivedDataCache/Art}"
    [[ $OPENBALLERN_ULTRA_ASSETS == /* ]] || { echo "Use an absolute asset directory." >&2; exit 2; }
    python3 Platforms/Ultra/Tools/fetch_art.py
    exec "$engine/Binaries/Mac/UnrealEditor-Cmd" "$project" -run=pythonscript \
        -EnablePlugins=PythonScriptPlugin,EditorScriptingUtilities \
        -script="$PWD/Platforms/Ultra/Tools/import_art.py" \
        -unattended -nullrhi -NoSound -nosplash -nop4 -NoLiveCoding -NoCrashDialog \
        -corelimit="$OPENBALLERN_JOBS" ${OPENBALLERN_ULTRA_CACHE:+"-ZenDataPath=$OPENBALLERN_ULTRA_CACHE"}
fi
flags=(-j "$OPENBALLERN_JOBS" -Xswiftc -DOPENBALLERN_ULTRA)
if [[ $action == check || $action == capture ]]; then
    export OPENBALLERN_ULTRA_CHECK="$action"
    exec swift test "${flags[@]}" --filter UltraRideTests
fi
swift build "${flags[@]}" --product openballern
if [[ $action == run ]]; then
    bin="$(swift build --show-bin-path)"
    exec "$bin/openballern" "${@:2}"
fi
