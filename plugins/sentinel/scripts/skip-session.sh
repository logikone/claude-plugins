#!/usr/bin/env bash
# Tests whether one session entry from list-sessions.sh's JSON array should
# be skipped (ephemeral housekeeping, not a real work session). Checks cwd
# first — claude-mem's own observer-session polling always runs under
# ~/.claude-mem/observer-sessions/<n>, regardless of what name it currently
# shows — then falls back to skip-pattern.sh's name regex for anything
# without a recognizable cwd.
#
# Usage: skip-session.sh <<< '<one JSON session object>'
#        exit 0 = skip, exit 1 = real session
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

entry=$(cat)
cwd=$(jq -r '.cwd // empty' <<< "$entry")
name=$(jq -r '.name // empty' <<< "$entry")

case "$cwd" in
  *.claude-mem/observer-sessions/*) exit 0 ;;
esac

[ -n "$name" ] || exit 1
bash "$SCRIPT_DIR/skip-pattern.sh" "$name"
