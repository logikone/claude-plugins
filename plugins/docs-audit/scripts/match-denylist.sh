#!/usr/bin/env bash
# match-denylist.sh — exit 0 if path matches operational denylist, 1 otherwise.
# Operational denylist = base patterns from references/operational-paths.md
#                       + extra_operational_paths from .docs-audit.json (if present).
# Usage: match-denylist.sh <path>
set -euo pipefail

PATH_ARG="${1:?usage: match-denylist.sh <path>}"

# Base patterns — keep in sync with references/operational-paths.md.
# Note: bash globstar `**` in `[[ ]]` requires at least one path segment, so we
# include explicit top-level / direct-child siblings for the SKILL/agent/CLAUDE
# patterns. These are mechanical helpers — they cover the same operational
# categories enumerated in the reference doc.
BASE_PATTERNS=(
  'SKILL.md'
  '**/SKILL.md'
  '**/agents/*.md'
  '**/agents/**/*.md'
  '**/hooks/**'
  '**/references/**'
  '**/.claude-plugin/**'
  '.claude-plugin/**'
  'CLAUDE.md'
  '**/CLAUDE.md'
)

# Load extra patterns from config if present
EXTRA_PATTERNS=()
if [[ -f .docs-audit.json ]]; then
  while IFS= read -r p; do
    [[ -n "$p" ]] && EXTRA_PATTERNS+=("$p")
  done < <(jq -r '.extra_operational_paths[]? // empty' .docs-audit.json 2>/dev/null || true)
fi
if [[ -f .docs-audit.local.json ]]; then
  while IFS= read -r p; do
    [[ -n "$p" ]] && EXTRA_PATTERNS+=("$p")
  done < <(jq -r '.extra_operational_paths[]? // empty' .docs-audit.local.json 2>/dev/null || true)
fi

# Glob match function — uses bash extglob with globstar enabled.
shopt -s globstar extglob nullglob

matches() {
  local pattern="$1"; local path="$2"
  # shellcheck disable=SC2053
  [[ "$path" == $pattern ]]
}

for pattern in "${BASE_PATTERNS[@]}" "${EXTRA_PATTERNS[@]}"; do
  if matches "$pattern" "$PATH_ARG"; then
    exit 0
  fi
done

exit 1
