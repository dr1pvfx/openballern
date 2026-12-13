#!/bin/bash
# Link standalone preview tools against the same debug app and LiveKit
# dependencies SwiftPM built. Exclude only the app's entry point.
set -euo pipefail
bin="$1"
shift
objects=()
while IFS= read -r obj; do
    if [[ "$obj" != */Application.swift.o ]]; then objects+=("$obj"); fi
done < "$bin/openballern.product/Objects.LinkFileList"
swiftc -parse-as-library -I "$bin/Modules" -F "$bin" \
    -Xcc "-fmodule-map-file=$bin/CLiveKitProto.build/module.modulemap" \
    -Xcc "-fmodule-map-file=$bin/LKObjCHelpers.build/module.modulemap" \
    -Xlinker -rpath -Xlinker "$bin" "${objects[@]}" "$@"
