#!/usr/bin/env bash
# Pull-side backstop for sentinel announcements: on session start, read the
# shared registry directly so active sentinels are visible even if their
# push-side broadcast message was missed, denied, or arrives before this
# session is ready to receive cross-session messages.
set -euo pipefail

REGISTRY_DIR="${SENTINEL_REGISTRY_DIR:-$HOME/.claude/sentinels}"
REGISTRY="${SENTINEL_REGISTRY:-$REGISTRY_DIR/registry.json}"

[ -f "$REGISTRY" ] || exit 0
command -v jq >/dev/null 2>&1 || exit 0

count=$(jq 'length' "$REGISTRY" 2>/dev/null || echo 0)
[ "$count" -gt 0 ] || exit 0

now_epoch=$(date -u +%s)

lines=$(jq -r --argjson now "$now_epoch" '
  .[] |
  (($now - (.last_seen | strptime("%Y-%m-%dT%H:%M:%SZ") | mktime)) / 60 | floor) as $age_min |
  "- \(.name): \(.purpose) | scope: \(.scope) | last seen \($age_min)m ago | relay via SendMessage to \"\(.session_ref)\""
' "$REGISTRY" 2>/dev/null || echo "")

[ -z "$lines" ] && exit 0

context=$(cat <<EOF
[Active sentinels — sessions watching for hand-offs on this machine]
$lines

If you hit something matching a sentinel's purpose/scope during this
session, relay it via SendMessage instead of solving it out-of-scope
yourself. Entries with a "last seen" past ~35 minutes may be stale (their
session ended without deregistering) — a SendMessage to a stale one will
simply fail, which is harmless.
EOF
)

printf '{"hookSpecificOutput": {"hookEventName": "SessionStart", "additionalContext": %s}}' \
  "$(printf '%s' "$context" | jq -Rs .)"
