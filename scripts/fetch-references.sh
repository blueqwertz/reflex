#!/usr/bin/env bash
# Holt die Referenz-Projekte aus docs/SOURCES.md als shallow clones nach references/.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p references
repos=(
  openclaw/AXorcist
  openclaw/Peekaboo
  iFurySt/open-codex-computer-use
  JUNERDD/Atd
  vercel-labs/agent-desktop
  Draxo-io/spit
)
for r in "${repos[@]}"; do
  dir="references/${r##*/}"
  if [ -d "$dir/.git" ]; then git -C "$dir" pull --ff-only --depth 1 -q; else git clone --depth 1 -q "https://github.com/$r.git" "$dir"; fi
  echo "✓ $r"
done
