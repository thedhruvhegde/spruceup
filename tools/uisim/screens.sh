#!/usr/bin/env bash
# Regenerates docs/uisim/report.md, the HTML pages and the PNG screenshots (844x390 + 390x844, dsf 2).
#   tools/uisim/screens.sh                    full matrix lint + screenshots
#   tools/uisim/screens.sh --quick            phones at text scale 1.0 only
#   tools/uisim/screens.sh --uploaded-icons   draw art/ui/icons/png/* (suffix _icons)
set -euo pipefail
cd "$(dirname "$0")/../.."
manifest=$(mktemp --suffix=.json)
trap 'rm -f "$manifest"' EXIT
~/.cargo/bin/lune run tools/uisim/lint -- --screens --manifest "$manifest" "$@"
NODE_PATH=${NODE_PATH:-/opt/node-tools/node_modules} node tools/uisim/capture.js "$manifest"
