#!/usr/bin/env bash
# Holt die Referenz-Projekte aus docs/SOURCES.md als shallow clones nach references/.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p references
repos=(
  openclaw/AXorcist
  openclaw/Peekaboo
  iFurySt/open-codex-computer-use
  reason-machines/OpenAra
  JUNERDD/Atd
  vercel-labs/agent-desktop
  Draxo-io/spit
  FluidInference/FluidAudio
  simonw/cohere-transcribe-ui
  https://huggingface.co/spaces/rjwittams/earshot
)
for r in "${repos[@]}"; do
  dir="references/${r##*/}"
  case "$r" in https://*) url="$r" ;; *) url="https://github.com/$r.git" ;; esac
  if [ -d "$dir/.git" ]; then git -C "$dir" pull --ff-only --depth 1 -q; else git clone --depth 1 -q "$url" "$dir"; fi
  echo "✓ $r"
done
