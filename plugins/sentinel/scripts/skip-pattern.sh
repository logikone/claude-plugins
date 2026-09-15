#!/usr/bin/env bash
# Tests whether a peer session name looks like an ephemeral subagent rather
# than a real work session worth announcing to. Ephemeral names churn every
# poll cycle and vanish before acting on a message.
#
# Usage: skip-pattern.sh "<name>"   — exit 0 (skip) or 1 (real session)
#
# Default patterns, empirically observed on this harness:
#   - "observer-sessions-XX"  — short-lived internal watcher subagents
#   - "####-##"               — bare numeric placeholder names before a
#                               session renames itself to something readable
#
# Override via SENTINEL_SKIP_PATTERNS: newline-separated extended regexes,
# matched against the whole name (anchored).
set -euo pipefail

name="${1:-}"
[ -z "$name" ] && exit 1

default_patterns='^observer-sessions-[0-9a-f]+$
^[0-9]{4}-[0-9a-z]{2}$'

patterns="${SENTINEL_SKIP_PATTERNS:-$default_patterns}"

while IFS= read -r pattern; do
  [ -z "$pattern" ] && continue
  if [[ "$name" =~ $pattern ]]; then
    exit 0
  fi
done <<< "$patterns"

exit 1
