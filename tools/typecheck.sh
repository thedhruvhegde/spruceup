#!/usr/bin/env bash
# Strict type-check of pure shared modules (no Roblox globals) with luau-analyze.
# Roblox-facing files (services, controllers, renderers) need luau-lsp + Roblox
# definitions (A-4) and are excluded here.
set -euo pipefail
cd "$(dirname "$0")/.."
files=$(grep -rL -E '\bgame:|\bInstance\.new|\bworkspace\b|\btask\.|getfenv' src/shared --include='*.luau' || true)
luau-analyze $files
echo "typecheck OK: $(echo "$files" | wc -w) pure shared modules"
