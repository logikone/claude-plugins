#!/usr/bin/env bash
# match-denylist.sh — exit 0 if path matches operational denylist, 1 otherwise.
# Operational denylist = base patterns from references/operational-paths.md
#                       + extra_operational_paths from .docs-audit.json (if present).
# Usage: match-denylist.sh <path>
# <path> is repo-relative. Config is read from the repo root, not the cwd.
set -euo pipefail

# shellcheck source=./repo-root.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/repo-root.sh"

PATH_ARG="${1:?usage: match-denylist.sh <path>}"

cd "$(docs_audit_repo_root)"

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
  'AGENTS.md'
  '**/AGENTS.md'
)

# Load extra patterns from config if present
EXTRA_PATTERNS=()

load_extras_from() {
  local file="$1"
  [[ -f "$file" ]] || return 0
  local extras_raw
  if ! extras_raw=$(jq -e '.extra_operational_paths // [] | if type == "array" then . else error("not array") end' -c "$file" 2>&1); then
    echo "WARN: $file: extra_operational_paths is malformed or wrong type — using base patterns only ($extras_raw)" >&2
    return 0
  fi
  while IFS= read -r p; do
    [[ -n "$p" ]] && EXTRA_PATTERNS+=("$p")
  done < <(echo "$extras_raw" | jq -r '.[]')
}

# Union-merge extras across shared + local files (vs load-config.sh's replace-merge).
# Rationale: for a denylist, a local override should add protection, never strip it.
load_extras_from .docs-audit.json
load_extras_from .docs-audit.local.json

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
