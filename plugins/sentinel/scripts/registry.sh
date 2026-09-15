#!/usr/bin/env bash
# Shared registry of active sentinel sessions, so any session (this machine,
# any repo) can discover "who is watching for what" instead of only reacting
# to a push announcement. One JSON array at $SENTINEL_REGISTRY.
#
# Usage:
#   registry.sh register <id> <name> <purpose> <scope> <session-ref>
#   registry.sh deregister <id>
#   registry.sh touch <id>              # bump last_seen, prove the sentinel is alive
#   registry.sh list                    # full JSON array
#   registry.sh get <id>                # one entry's JSON, empty if absent
set -euo pipefail

REGISTRY_DIR="${SENTINEL_REGISTRY_DIR:-$HOME/.claude/sentinels}"
REGISTRY="${SENTINEL_REGISTRY:-$REGISTRY_DIR/registry.json}"
LOCK_DIR="$REGISTRY.lock"

mkdir -p "$REGISTRY_DIR"
[ -f "$REGISTRY" ] || echo '[]' > "$REGISTRY"

_with_lock() {
  local tries=0
  until mkdir "$LOCK_DIR" 2>/dev/null; do
    tries=$((tries + 1))
    [ "$tries" -gt 50 ] && { echo "registry.sh: lock timeout" >&2; exit 1; }
    sleep 0.1
  done
  trap 'rmdir "$LOCK_DIR" 2>/dev/null || true' EXIT
  "$@"
  rmdir "$LOCK_DIR" 2>/dev/null || true
  trap - EXIT
}

_register() {
  local id="$1" name="$2" purpose="$3" scope="$4" session_ref="$5"
  local now
  now=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  local tmp
  tmp=$(mktemp)
  jq --arg id "$id" --arg name "$name" --arg purpose "$purpose" \
     --arg scope "$scope" --arg ref "$session_ref" --arg now "$now" '
    map(select(.id != $id)) + [{
      id: $id, name: $name, purpose: $purpose, scope: $scope,
      session_ref: $ref, started_at: $now, last_seen: $now
    }]
  ' "$REGISTRY" > "$tmp"
  mv "$tmp" "$REGISTRY"
}

_deregister() {
  local id="$1"
  local tmp
  tmp=$(mktemp)
  jq --arg id "$id" 'map(select(.id != $id))' "$REGISTRY" > "$tmp"
  mv "$tmp" "$REGISTRY"
}

_touch() {
  local id="$1"
  local now
  now=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  local tmp
  tmp=$(mktemp)
  jq --arg id "$id" --arg now "$now" \
    'map(if .id == $id then .last_seen = $now else . end)' "$REGISTRY" > "$tmp"
  mv "$tmp" "$REGISTRY"
}

cmd="${1:-}"
case "$cmd" in
  register)
    shift
    _with_lock _register "$@"
    ;;
  deregister)
    shift
    _with_lock _deregister "$@"
    ;;
  touch)
    shift
    _with_lock _touch "$@"
    ;;
  list)
    cat "$REGISTRY"
    ;;
  get)
    jq --arg id "$2" '.[] | select(.id == $id)' "$REGISTRY"
    ;;
  *)
    echo "usage: registry.sh {register|deregister|touch|list|get} ..." >&2
    exit 1
    ;;
esac
