#!/usr/bin/env bash
# Structured session list, in place of parsing ListAgents' prose table.
# `claude agents --json` gives cwd and a stable sessionId per session —
# cwd is a far more reliable ephemeral-session signal than a name regex
# (claude-mem's internal observer-session housekeeping always runs under
# ~/.claude-mem/observer-sessions/<n>, whatever name it currently shows),
# and sessionId survives a mid-flight rename that breaks name-based
# SendMessage targeting.
#
# Usage: list-sessions.sh   — prints a JSON array, excluding this session
# itself (matched on $CLAUDE_CODE_SESSION_ID).
set -euo pipefail

self="${CLAUDE_CODE_SESSION_ID:-}"

claude agents --json | jq --arg self "$self" '
  map(select(.sessionId != $self))
'
