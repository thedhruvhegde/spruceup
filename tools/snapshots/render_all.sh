#!/usr/bin/env bash
# Full snapshot pipeline (run from the repo root).
#   BPY=<blender-python> tools/snapshots/render_all.sh
set -euo pipefail
BPY="${BPY:-python3}"
LUNE="${LUNE:-$HOME/.cargo/bin/lune}"
OUT=tools/snapshots/out
"$LUNE" run tools/snapshots/build_rooms.luau "$OUT"
"$LUNE" run tools/snapshots/mockups/ui_data.luau
# rooms: corner + top for every room, all four ViewCamera modes for three of them
"$BPY" -W ignore tools/snapshots/render_rooms.py "$OUT" docs/snapshots/rooms --modes corner,top \
  --all-modes cozy_cabin,halloween_attic,starship_cabin --samples 40
# element sheet
"$BPY" -W ignore tools/snapshots/render_elements.py "$OUT" docs/snapshots/elements.png
# phone-shaped backgrounds for the screen mockups
BG=tools/snapshots/mockups/bg; TMP=$(mktemp -d)
mkdir -p "$BG"
"$BPY" -W ignore tools/snapshots/render_rooms.py "$OUT" "$TMP/l" --rooms cozy_cabin --modes wall --width 1688 --height 780 --samples 32
"$BPY" -W ignore tools/snapshots/render_rooms.py "$OUT" "$TMP/p" --rooms cozy_cabin --modes corner,wall --width 780 --height 1688 --samples 32
cp "$TMP/l/cozy_cabin_wall.png" "$BG/cozy_cabin_wall.png"
cp "$TMP/p/cozy_cabin_corner.png" "$BG/cozy_cabin_portrait.png"
cp "$TMP/p/cozy_cabin_wall.png" "$BG/cozy_cabin_wall_portrait.png"
# screens
NODE_PATH="$(npm root -g)" node tools/snapshots/mockups/capture.js docs/snapshots/screens
