#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/dist/openballern.app/Contents/MacOS/openballern"
test -x "$app" || ./scripts/build.sh
codex mcp add openballern -- "$app" --mcp
codex mcp get openballern
