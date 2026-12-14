#!/bin/bash
# Mac developer workflow. Only dev-app stages a runnable app outside this checkout.
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-build}" in
    build|check|capture|hamburg|sequence|assets|metahuman|dev-app|run) action=${1:-build} ;;
    *) echo "Usage: $0 [build|check|capture|hamburg|sequence|assets|metahuman|dev-app|run [--normal|--ultra]]" >&2; exit 2 ;;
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
ultra_editor_script() {
    "$engine/Binaries/Mac/UnrealEditor-Cmd" "$project" -run=pythonscript \
        -EnablePlugins=PythonScriptPlugin,EditorScriptingUtilities \
        -script="$PWD/Platforms/Ultra/Tools/$1" \
        -unattended -nullrhi -NoSound -nosplash -nop4 -NoLiveCoding -NoCrashDialog \
        -corelimit="$OPENBALLERN_JOBS" ${OPENBALLERN_ULTRA_CACHE:+"-ZenDataPath=$OPENBALLERN_ULTRA_CACHE"}
}
if [[ ! -s Platforms/Ultra/Content/Ride/Cyclist.uasset || ! -s Platforms/Ultra/Content/Ride/Survey.uasset ||
      ! -s Platforms/Ultra/Content/Ride/Course.uasset ||
      ( -s Platforms/Ultra/Content/RoadKit/Asphalt.uasset && ( ! -s Platforms/Ultra/Content/Ride/Relief.uasset ||
        ! -s Platforms/Ultra/Content/Ride/Tide.uasset ) ) ||
      ( -s Platforms/Ultra/Content/RoadKit/Fir.uasset && ( ! -s Platforms/Ultra/Content/RoadKit/Petals.uasset ||
        ! -s Platforms/Ultra/Content/RoadKit/Frost.uasset ) ) ]]; then
    ultra_editor_script ride_materials.py
fi
if [[ $action == assets ]]; then
    export OPENBALLERN_ULTRA_ASSETS="${OPENBALLERN_ULTRA_ASSETS:-$PWD/Platforms/Ultra/DerivedDataCache/Art}"
    [[ $OPENBALLERN_ULTRA_ASSETS == /* ]] || { echo "Use an absolute asset directory." >&2; exit 2; }
    python3 Platforms/Ultra/Tools/fetch_art.py
    ultra_editor_script import_art.py
    ultra_editor_script ride_materials.py
    exit 0
fi
if [[ $action == metahuman ]]; then
    data="$engine/Plugins/MetaHuman/MetaHumanCharacter/Content/Optional"
    [[ -d "$data/TextureSynthesis" && -d "$data/BodyTextures" ]] || {
        echo "Install MetaHuman Creator core data from the engine's modules in Epic Games Launcher." >&2
        exit 1
    }
    "$engine/Binaries/Mac/UnrealEditor-Cmd" "$project" -run=pythonscript \
        -EnablePlugins=PythonScriptPlugin,EditorScriptingUtilities,MetaHumanCharacter,GeometryScripting \
        -script="$PWD/Platforms/Ultra/Tools/metahuman.py" -RenderOffscreen -AllowCommandletRendering \
        -unattended -NoSound -nosplash -nop4 -NoLiveCoding -NoCrashDialog \
        -corelimit="$OPENBALLERN_JOBS" ${OPENBALLERN_ULTRA_CACHE:+"-ZenDataPath=$OPENBALLERN_ULTRA_CACHE"}
    test -s Platforms/Ultra/Content/Ride/Sprinter.uasset
    exit 0
fi
flags=(-j "$OPENBALLERN_JOBS" -Xswiftc -DOPENBALLERN_ULTRA)
if [[ $action == check || $action == capture || $action == hamburg || $action == sequence ]]; then
    export OPENBALLERN_ULTRA_CHECK="$action"
    exec swift test "${flags[@]}" --filter UltraRideTests
fi
if [[ $action == dev-app ]]; then
    out="${OPENBALLERN_ULTRA_OUTPUT:?Set OPENBALLERN_ULTRA_OUTPUT to a new absolute directory}"
    [[ $out == /* && ! -e $out ]] || { echo "Choose a new absolute output directory." >&2; exit 2; }
    mkdir -p "$(dirname "$out")"
    mkdir "$out"
    app="$out/openballern ULTRA.app"
    # Reuse the complete dev bundle, including the host frameworks and resources.
    # Only the host executable needs the extra Swift compilation condition.
    OPENBALLERN_APP_OUTPUT="$app" scripts/build.sh --dev
fi
swift build "${flags[@]}" --product openballern
if [[ $action == dev-app ]]; then
    stage="$out/BallernUltra"
    mkdir -p "$stage"/{Config,Binaries/Mac,Content} "$out/Scratch"
    cp -X "$project" "$stage/"
    cp -X Platforms/Ultra/Config/Default*.ini "$stage/Config/"
    cp -X Platforms/Ultra/Binaries/Mac/{UnrealEditor.modules,libUnrealEditor-BallernUltra.dylib} "$stage/Binaries/Mac/"
    for kit in Ride RoadKit; do
        if [[ -d Platforms/Ultra/Content/$kit ]]; then
            ditto --norsrc --noextattr "Platforms/Ultra/Content/$kit" "$stage/Content/$kit"
        fi
    done
    cp -X "$(swift build --show-bin-path)/openballern" "$app/Contents/MacOS/"
    plist="$app/Contents/Info.plist"
    plutil -insert OPENBALLERN_ULTRA_EDITOR -string "$editor" "$plist"
    plutil -insert OPENBALLERN_ULTRA_PROJECT -string "$stage/BallernUltra.uproject" "$plist"
    plutil -insert OPENBALLERN_ULTRA_SCRATCH -string "$out/Scratch" "$plist"
    if [[ -n ${OPENBALLERN_ULTRA_CACHE:-} ]]; then
        plutil -insert OPENBALLERN_ULTRA_CACHE -string "$OPENBALLERN_ULTRA_CACHE" "$plist"
    fi
    codesign --force --sign - "$app"
    codesign --verify --deep --strict "$app"
    echo "$app"
fi
if [[ $action == run ]]; then
    bin="$(swift build --show-bin-path)"
    exec "$bin/openballern" "${@:2}"
fi
