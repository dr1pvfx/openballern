#!/bin/bash
# Cook a standalone renderer. Run scripts/ultra.sh assets and metahuman first.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -z ${OPENBALLERN_HEAVY_TICKET:-} ]]; then
    exec scripts/heavy -- scripts/package-ultra.sh "$@"
fi
if [[ $# != 1 || $1 != /* || -e $1 || -L $1 ]]; then
    echo "Usage: scripts/package-ultra.sh NEW_ABSOLUTE_ARCHIVE_DIR" >&2
    exit 2
fi
engine="${UE_ROOT:-/Users/Shared/Epic Games/UE_5.9}/Engine"
project="$PWD/Platforms/Ultra/BallernUltra.uproject"
for asset in Ride/{Cyclist,Survey,Sprinter,Course,Relief,Tide} \
    RoadKit/{Asphalt,Grass,Tree,Boulder,Crag,Cliff,Sand,Snow,Stone,Fir,Petals,Frost}; do
    test -s "Platforms/Ultra/Content/$asset.uasset" || { echo "Missing $asset" >&2; exit 1; }
done
cook="-corelimit=$OPENBALLERN_JOBS -NoSound"
if [[ -n ${OPENBALLERN_ULTRA_CACHE:-} ]]; then
    cook+=" -ZenDataPath=\"$OPENBALLERN_ULTRA_CACHE\""
fi
/bin/bash "$engine/Build/BatchFiles/RunUAT.sh" BuildCookRun -project="$project" \
    -platform=Mac -clientconfig=Shipping -architecture=arm64 -noP4 -unattended -utf8output \
    -nocompileeditor -build -cook -stage -pak -iostore -compressed -nodebuginfo \
    -ubtargs="-MaxParallelActions=$OPENBALLERN_JOBS" \
    -additionalcookeroptions="$cook"
# UE 5.9's Mac -archive copies the bare binary app. Xcode assembles the
# complete product, with the cooked content and runtime libraries, in Stage.
name=BallernUltra-Mac-Shipping.app
staged="$PWD/Platforms/Ultra/Saved/StagedBuilds/Mac/$name"
test -s "$staged/Contents/MacOS/BallernUltra-Mac-Shipping"
test -s "$staged/Contents/UE/BallernUltra/Content/Paks/BallernUltra-Mac.ucas"
mkdir "$1"
ditto --noextattr --norsrc "$staged" "$1/$name"
contents="$1/$name/Contents"
binary="$contents/MacOS/BallernUltra-Mac-Shipping"
# Remove the fallback search paths into the developer's engine installation.
# Resolve every non-system runtime dependency inside this app before signing.
python3 - "$binary" <<'PY'
from pathlib import Path
import re, subprocess, sys

binary = Path(sys.argv[1])
contents = binary.parent.parent
def dependencies(flag, path):
    return subprocess.check_output(["otool", flag, str(path)], text=True)

options = []
folders = []
for rpath in re.findall(r"cmd LC_RPATH\s+cmdsize \d+\s+path (.*?) \(offset", dependencies("-l", binary)):
    folder = Path(rpath.replace("@loader_path", str(binary.parent)).replace("@executable_path", str(binary.parent))).resolve()
    if not folder.is_relative_to(contents.resolve()) or not folder.is_dir():
        options.extend(["-delete_rpath", rpath])
    else:
        folders.append(folder)
for library in re.findall(r"^\s+@rpath/(\S+)", dependencies("-L", binary), re.M):
    if any((folder / library).is_file() for folder in folders):
        continue
    # The 5.9 Mac stage shortens the ONNX library name. Match its Mach-O
    # install name instead of looking in the editor's ThirdParty directory.
    matches = [p for folder in folders for p in folder.glob("*.dylib")
               if "@rpath/" + library in dependencies("-D", p).splitlines()]
    if not matches:
        sys.exit(f"Missing bundled library: {library}")
    options.extend(["-change", "@rpath/" + library, "@rpath/" + sorted(matches)[0].name])
if options:
    subprocess.run(["install_name_tool", *options, str(binary)], check=True)
PY
codesign --force --sign - "$1/$name"
codesign --verify --deep --strict "$1/$name"
echo "$1/$name"
