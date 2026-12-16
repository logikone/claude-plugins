#!/usr/bin/env bash
# Shared registry of active sentinel sessions, so any session (this machine,
# any repo) can discover "who is watching for what" instead of only reacting
# to a push announcement. One JSON array at $SENTINEL_REGISTRY.
#
# Usage:
#   registry.sh register <id> <name> <purpose> <scope> <session-ref>
#   registry.sh deregister <id>
#   registry.sh touch <id>              # bump last_seen, prove the sentinel is alive
#   registry.sh update <id> [--name N] [--purpose P] [--scope S] [--session-ref R]
#                                        # patch only the given fields; prints
#                                        # {entry, changed_fields, reannounce} —
#                                        # reannounce is true when purpose,
#                                        # scope, or session_ref actually
#                                        # changed, telling the caller to
#                                        # re-broadcast to known peers
#   registry.sh list                    # full JSON array
#   registry.sh get <id>                # one entry's JSON, empty if absent
#   registry.sh get-by-name <name>      # one entry's JSON, empty if absent —
#                                        # for resuming a sentinel by name
#                                        # instead of minting a fresh id
set -euo pipefail

REGISTRY_DIR="${SENTINEL_REGISTRY_DIR:-$HOME/.claude/sentinels}"
REGISTRY="${SENTINEL_REGISTRY:-$REGISTRY_DIR/registry.json}"
LOCK_DIR="$REGISTRY.lock"

mkdir -p "$REGISTRY_DIR"
[ -f "$REGISTRY" ] || echo '[]' > "$REGISTRY"

# The lock is a directory that holds the pid of its writer. mkdir alone is not
# exclusive: the uutils mkdir of Ubuntu 26.04 can exit 0 for two racing calls.
# The writer that creates the pid file with O_EXCL (noclobber) holds the lock.
_claim_lock() {
  ( set -C; printf '%s' "$$" > "$LOCK_DIR/pid" ) 2>/dev/null
}

# Removes the lock only while it holds this pid. rmdir fails when another
# writer claimed the directory after the pid file went, so that claim stays.
_release_lock() {
  if [ "$(cat "$LOCK_DIR/pid" 2>/dev/null || true)" = "$$" ]; then
    rm -f "$LOCK_DIR/pid"
    rmdir "$LOCK_DIR" 2>/dev/null || true
  fi
}

_with_lock() {
  local tries=0 holder
  until mkdir "$LOCK_DIR" 2>/dev/null && _claim_lock; do
    holder=$(cat "$LOCK_DIR/pid" 2>/dev/null || true)
    # A writer that died holding the lock would block every later write.
    if [ -n "$holder" ] && ! kill -0 "$holder" 2>/dev/null \
      && [ "$(cat "$LOCK_DIR/pid" 2>/dev/null || true)" = "$holder" ]; then
      rm -f "$LOCK_DIR/pid"
      rmdir "$LOCK_DIR" 2>/dev/null || true
      continue
    fi
    tries=$((tries + 1))
    [ "$tries" -gt 50 ] && { echo "registry.sh: lock timeout" >&2; exit 1; }
    sleep 0.1
  done
  trap _release_lock EXIT
  "$@"
  _release_lock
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

_update() {
  local id="$1"
  shift
  local name="" purpose="" scope="" session_ref=""
  local has_name=0 has_purpose=0 has_scope=0 has_ref=0

  while [ $# -gt 0 ]; do
    case "$1" in
      --name) name="$2"; has_name=1; shift 2 ;;
      --purpose) purpose="$2"; has_purpose=1; shift 2 ;;
      --scope) scope="$2"; has_scope=1; shift 2 ;;
      --session-ref) session_ref="$2"; has_ref=1; shift 2 ;;
      *) echo "registry.sh update: unknown flag $1" >&2; exit 1 ;;
    esac
  done

  local existing
  existing=$(jq --arg id "$id" '.[] | select(.id == $id)' "$REGISTRY")
  if [ -z "$existing" ]; then
    echo "registry.sh update: no entry for id $id" >&2
    exit 1
  fi

  local now tmp
  now=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  tmp=$(mktemp)

  jq --arg id "$id" --arg now "$now" \
     --arg name "$name" --argjson has_name "$has_name" \
     --arg purpose "$purpose" --argjson has_purpose "$has_purpose" \
     --arg scope "$scope" --argjson has_scope "$has_scope" \
     --arg session_ref "$session_ref" --argjson has_ref "$has_ref" '
    map(if .id == $id then
      (if $has_name == 1 then .name = $name else . end) |
      (if $has_purpose == 1 then .purpose = $purpose else . end) |
      (if $has_scope == 1 then .scope = $scope else . end) |
      (if $has_ref == 1 then .session_ref = $session_ref else . end) |
      .last_seen = $now
    else . end)
  ' "$REGISTRY" > "$tmp"

  local updated
  updated=$(jq --arg id "$id" '.[] | select(.id == $id)' "$tmp")
  mv "$tmp" "$REGISTRY"

  jq -n --argjson old "$existing" --argjson new "$updated" '
    ["name", "purpose", "scope", "session_ref"]
    | map(select($old[.] != $new[.])) as $changed
    | {
        entry: $new,
        changed_fields: $changed,
        reannounce: ($changed | any(. == "purpose" or . == "scope" or . == "session_ref"))
      }
  '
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
  update)
    shift
    _with_lock _update "$@"
    ;;
  list)
    cat "$REGISTRY"
    ;;
  get)
    jq --arg id "$2" '.[] | select(.id == $id)' "$REGISTRY"
    ;;
  get-by-name)
    jq --arg name "$2" 'map(select(.name == $name)) | .[0] // empty' "$REGISTRY"
    ;;
  *)
    echo "usage: registry.sh {register|deregister|touch|update|list|get|get-by-name} ..." >&2
    exit 1
    ;;
esac
