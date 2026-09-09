#!/bin/bash
# jq filters in this file are single-quoted on purpose: $p, $t, $id and
# friends are jq variables bound with --arg, not shell expansions. The
# directive must precede the first command to apply file-wide.
# shellcheck disable=SC2016
# Read/write helper for .jira-workflow.cache.json.
#
# The cache holds Jira metadata that would otherwise cost a live API call on
# every skill run: workflow transition IDs, the story-points field, the sprint
# field, and the Atlassian cloud ID. Both `transitions` and
# `story_points_field` are keyed by project first, then issue type — Jira
# scopes workflows and fields per project, not just per issue type.
#
# `sprint_field` is keyed by project alone. Jira scopes the sprint field to a
# project's board, not to an issue type, so a second level would be a lie
# about where the value comes from.
#
# `get` never writes. Read-only skills (jira-sprint, jira-sprint-review) can
# call it without risking the self-heal write that belongs to jira-quality,
# jira-create, and the transition skills.
#
# Usage:
#   jw-cache.sh transition  get <project> <type> <from> <to>
#   jw-cache.sh transition  put <project> <type> <from> <to> <id>
#   jw-cache.sh points-field get <project> <type>
#   jw-cache.sh points-field put <project> <type> <json>
#   jw-cache.sh sprint-field get <project>
#   jw-cache.sh sprint-field put <project> <json>
#   jw-cache.sh cloud-id    get
#   jw-cache.sh cloud-id    put <id>
#   jw-cache.sh path                       Print the cache file path
#
# Exit codes: 0 hit or write ok, 1 cache miss (empty stdout), 2 usage error.

# Sourced before `set -e`; see the note in jw-config.sh.
# shellcheck source=../hooks/scripts/load-config.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")/../hooks/scripts" && pwd)/load-config.sh"

set -euo pipefail

CACHE="$(_jw_find_root)/.jira-workflow.cache.json"

_usage() {
  sed -n '/^# Usage:/,/^# Exit codes/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2
  exit 2
}

_read_cache() {
  # A missing or corrupt cache reads as empty rather than failing. The cache is
  # a performance layer; every caller has a live-Jira fallback.
  [ -f "$CACHE" ] || { echo '{}'; return 0; }
  jq '.' "$CACHE" 2>/dev/null || echo '{}'
}

# Read-modify-write. Takes a jq filter that receives the current cache as `.`
# and returns the updated object. Writes via mktemp + mv so a concurrent
# reader never sees a half-written file, and refreshes cached_at.
_write_cache() {
  local filter="$1"; shift
  local tmp updated
  updated=$(_read_cache | jq \
    --arg now "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    "$filter | .cached_at = \$now" "$@")
  tmp=$(mktemp "${CACHE}.XXXXXX")
  printf '%s\n' "$updated" > "$tmp"
  mv "$tmp" "$CACHE"
}

# Prints the value at a path, or exits 1 with empty stdout on a miss.
_get_path() {
  local value
  value=$(_read_cache | jq -r "$@")
  if [ -z "$value" ] || [ "$value" = "null" ]; then
    exit 1
  fi
  printf '%s\n' "$value"
}

case "${1:-}" in
  transition)
    case "${2:-}" in
      get)
        [ $# -eq 6 ] || _usage
        _get_path --arg p "$3" --arg t "$4" --arg f "$5" --arg to "$6" \
          '.transitions[$p][$t][$f][$to] // empty'
        ;;
      put)
        [ $# -eq 7 ] || _usage
        # setpath creates every missing level, so a first write against an
        # empty cache produces the full project/type/from/to nesting without
        # disturbing sibling entries.
        _write_cache 'setpath(["transitions",$p,$t,$f,$to]; $id)' \
          --arg p "$3" --arg t "$4" --arg f "$5" --arg to "$6" --arg id "$7"
        ;;
      *) _usage ;;
    esac
    ;;

  points-field)
    case "${2:-}" in
      get)
        [ $# -eq 4 ] || _usage
        # Emitted as compact JSON: callers need field_id, type, and values.
        _get_path -c --arg p "$3" --arg t "$4" \
          '.story_points_field[$p][$t] // empty'
        ;;
      put)
        [ $# -eq 5 ] || _usage
        printf '%s' "$5" | jq -e 'type == "object"' >/dev/null 2>&1 || {
          echo "jw-cache: points-field put expects a JSON object, got: $5" >&2
          exit 2
        }
        _write_cache 'setpath(["story_points_field",$p,$t]; $v)' \
          --arg p "$3" --arg t "$4" --argjson v "$5"
        ;;
      *) _usage ;;
    esac
    ;;

  sprint-field)
    case "${2:-}" in
      get)
        [ $# -eq 3 ] || _usage
        # Compact JSON like points-field: callers need field_id and field_name.
        _get_path -c --arg p "$3" '.sprint_field[$p] // empty'
        ;;
      put)
        [ $# -eq 4 ] || _usage
        printf '%s' "$4" | jq -e 'type == "object"' >/dev/null 2>&1 || {
          echo "jw-cache: sprint-field put expects a JSON object, got: $4" >&2
          exit 2
        }
        _write_cache 'setpath(["sprint_field",$p]; $v)' \
          --arg p "$3" --argjson v "$4"
        ;;
      *) _usage ;;
    esac
    ;;

  cloud-id)
    case "${2:-}" in
      get)
        [ $# -eq 2 ] || _usage
        _get_path '.cloud_id // empty'
        ;;
      put)
        [ $# -eq 3 ] || _usage
        _write_cache '.cloud_id = $id' --arg id "$3"
        ;;
      *) _usage ;;
    esac
    ;;

  path)
    printf '%s\n' "$CACHE"
    ;;

  *)
    _usage
    ;;
esac
