#!/bin/bash
# jq filters in this file are single-quoted on purpose: $p, $t, $id and
# friends are jq variables bound with --arg, not shell expansions. The
# directive must precede the first command to apply file-wide.
# shellcheck disable=SC2016
# Read/write helper for .jira-workflow.cache.json.
#
# The cache holds Jira metadata that otherwise costs a live API call on every
# skill run: workflow transition IDs, custom field ids, the sprints of a
# project, the issue types of a project, and the Atlassian cloud ID.
#
# Issue types use the site and project as keys. With no known site, legacy CLI
# calls read and write project_types. Hosts always select a site before use.
#
# Keys for `transitions` start with the project, then the issue type. Jira
# scopes workflows per project, not only per issue type.
#
# `fields` is a role registry. A role names what a field is FOR — `points`,
# `sprint`, `epic_link` — not what Jira calls it. Jira custom field
# definitions are site-global, so `customfield_10014` means one thing across
# the whole instance. What varies per project is which id plays which role,
# and the option set behind it. The registry records that mapping, so it is
# keyed project first, then issue type, then role.
#
# A role scoped to the project rather than the issue type uses the type key
# `*`. Jira scopes the sprint field to a board, not to an issue type. `get`
# reads the exact type first and falls through to `*`.
#
# `get` never writes, so a skill can look something up without taking on the
# self-heal write that belongs to jira-quality, jira-create, and the
# transition skills.
#
# Usage:
#   jw-cache.sh transition  get <project> <type> <from> <to>
#   jw-cache.sh transition  put <project> <type> <from> <to> <id>
#   jw-cache.sh field       get <project> <type> <role>
#   jw-cache.sh field       put <project> <type> <role> <json>
#   jw-cache.sh field       ids <project>                  Every cached field id, one per line
#   jw-cache.sh points-field get <project> <type>          Alias for role points
#   jw-cache.sh points-field put <project> <type> <json>
#   jw-cache.sh sprint-field get <project>                 Alias for role sprint
#   jw-cache.sh sprint-field put <project> <json>
#   jw-cache.sh sprints     get <project>
#   jw-cache.sh sprints     put <project> <json array or object>
#   jw-cache.sh sprints     active <project>
#   jw-cache.sh issue       get <key>
#   jw-cache.sh issue       put <key> <json object>
#   jw-cache.sh issue       set-status <key> <status>
#   jw-cache.sh issue       set-parent <key> <parent-key-or-null>
#   jw-cache.sh issue       set-child-status <parent-key> <child-key> <status>
#   jw-cache.sh forget      field <project> <type> <role>
#   jw-cache.sh forget      transition <project> [<type>]
#   jw-cache.sh forget      sprints <project>
#   jw-cache.sh forget      issue <key>
#   jw-cache.sh forget      issue-types <project> [--site <id>]
#   jw-cache.sh issue-types get <project> [--json] [--site <id>]    One type name per line
#   jw-cache.sh issue-types put <project> <json array> [--site <id>] Each entry has a name
#   jw-cache.sh cloud-id    get
#   jw-cache.sh cloud-id    put <id>
#   jw-cache.sh path                       Print the cache file path
#
# Roles: points sprint epic_link
#
# `issue` holds one snapshot per issue key: parent, status, and the status of
# each known child. It exists so a parent-chain walk (jira-done) does not
# re-fetch the whole ancestor chain on every close. Every write is a targeted
# patch (set-status, set-parent, set-child-status), not a read-modify-fetch —
# invalidation happens on write, not on a schedule: a transition writes the
# new status the moment it happens, so the next read of that key is never
# stale by more than the caller's own last write.
#
# A role that Jira does not have is recorded as {"field_id": null}. That is a
# hit, not a miss: `get` prints it and exits 0. A caller reads `field_id` and
# skips the criterion. Without it, a project with no epic-link field pays the
# `*all` discovery fetch on every run forever, because lazy discovery has no
# way to remember that it already looked.
#
# Exit codes: 0 hit or write ok, 1 cache miss (empty stdout), 2 usage error.

# Sourced before `set -e`; see the note in jw-config.sh.
# shellcheck source=../hooks/scripts/load-config.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")/../hooks/scripts" && pwd)/load-config.sh"

set -euo pipefail

CACHE="$(_jw_find_root)/.jira-workflow.cache.json"

# Adding a role is a one-word edit here. An unknown role is a usage error
# rather than a silent write: a typo would otherwise cache an entry that
# nothing ever reads, and the caller would rediscover forever without a
# symptom.
_FIELD_ROLES="points sprint epic_link"

# Roles Jira scopes to the project (really the board) rather than the issue
# type. These must be written under the type key `*`.
_PROJECT_SCOPED_ROLES="sprint"

_usage() {
  sed -n '/^# Usage:/,/^# Exit codes/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2
  exit 2
}

_read_cache() {
  # A missing or unusable cache reads as empty rather than failing. The cache is
  # a performance layer; every caller has a live-Jira fallback. Unusable means
  # a blank file, invalid JSON, or JSON that is not exactly one object. The
  # next put replaces such a file.
  [ -f "$CACHE" ] || { echo '{}'; return 0; }
  jq -sec 'if length == 1 and (.[0] | type) == "object" then .[0] else empty end' \
    "$CACHE" 2>/dev/null || { _trace read-fallback "$(wc -c < "$CACHE" 2>/dev/null | tr -d ' ')"; echo '{}'; }
}

# JW_LOCK_TRACE names a file. When it is set, each lock event appends one line:
# time, pid, event, detail. Tests use it to see how two writers overlapped.
# One short append is atomic, so concurrent writers do not mix their lines.
_trace() {
  [ -n "${JW_LOCK_TRACE:-}" ] || return 0
  printf '%s %s %s\n' "${EPOCHREALTIME:-$(date +%s)}" "$$" "$*" >> "$JW_LOCK_TRACE" 2>/dev/null || true
}

# One writer at a time. Worktree sessions share the main checkout's cache, and
# each put is a read-modify-write, so two overlapping puts would lose one key.
# mkdir and an O_EXCL pid file are the lock, because flock does not exist on
# macOS.
#
# The lock never blocks a skill for long. A holder that died leaves its lock
# behind, so a waiter reclaims a lock whose pid is gone, or a pid-less lock
# older than a minute. A lock that is older than JW_LOCK_STALE_SECONDS (default
# 10) is taken over: a put takes milliseconds, so such a holder is hung. The age
# is the age of the lock, from its mtime, and not the time that this waiter has
# waited. A queue of waiters would otherwise each reach the limit and delete
# the lock of a live holder. Taking over can in rare cases let two writers
# overlap. That loses a cache key, which costs one live fetch.
#
# A holder that finishes cleanly removes its own lock and then exits. A waiter
# that read its pid can find the pid dead while a third writer already holds a
# fresh lock. Removing "the stale lock" then deletes a live one. So a waiter
# reclaims only when the same pid is still on file after the liveness check.
#
# A writer releases only a lock that still holds its pid. After a takeover the
# lock belongs to another writer. JW_LOCK_TRACE, when set, logs every acquire,
# release, reclaim, takeover, and write, so a CI log shows how keys were lost.
_LOCK="${CACHE}.lock"

_lock_age() {
  local m now
  m=$(stat -c %Y "$_LOCK" 2>/dev/null || stat -f %m "$_LOCK" 2>/dev/null) || return 1
  now=$(date +%s)
  echo $((now - m))
}

# The pid file, not the directory, decides who holds the lock. The uutils
# mkdir of Ubuntu 26.04 can exit 0 for both of two calls that race to create
# one directory, so mkdir alone lets two writers in. Noclobber makes bash open
# the pid file with O_EXCL, and the kernel lets exactly one writer create it.
# A writer that loses the claim waits and removes nothing.
_claim_pid() {
  ( set -C; printf '%s' "$$" > "$_LOCK/pid" ) 2>/dev/null
}

_lock() {
  local holder age stale="${JW_LOCK_STALE_SECONDS:-10}"
  case "$stale" in '' | *[!0-9]*) stale=10 ;; esac
  until mkdir "$_LOCK" 2>/dev/null && _claim_pid; do
    holder=$(cat "$_LOCK/pid" 2>/dev/null || true)
    if [ -n "$holder" ]; then
      if ! kill -0 "$holder" 2>/dev/null; then
        if [ "$(cat "$_LOCK/pid" 2>/dev/null || true)" = "$holder" ]; then
          _trace reclaim-dead "$holder"
          rm -rf "$_LOCK"
        fi
        continue
      fi
    elif [ -n "$(find "$_LOCK" -maxdepth 0 -mmin +1 2>/dev/null)" ]; then
      _trace reclaim-pidless
      rm -rf "$_LOCK"
      continue
    fi
    if age=$(_lock_age) && [ "$age" -gt "$stale" ]; then
      if [ "$(cat "$_LOCK/pid" 2>/dev/null || true)" = "$holder" ]; then
        _trace takeover "$holder" "$age"
        rm -rf "$_LOCK"
      fi
      continue
    fi
    sleep 0.05
  done
  _trace acquire
  trap _unlock EXIT
}

# Removes the lock only while it still holds this pid. After a takeover the
# lock belongs to another writer, and removing it would let a third writer in.
_unlock() {
  local owner
  owner=$(cat "$_LOCK/pid" 2>/dev/null || true)
  if [ "$owner" = "$$" ]; then
    _trace release
    rm -rf "$_LOCK"
  else
    _trace release-skip "$owner"
  fi
  trap - EXIT
}

# Read-modify-write. Takes a jq filter that receives the current cache as `.`
# and returns the updated object. Holds the lock across the read and the write.
# Writes via mktemp + mv so a concurrent reader never sees a half-written file,
# and refreshes cached_at.
_write_cache() {
  local filter="$1"; shift
  local tmp current updated
  _lock
  current=$(_read_cache)
  updated=$(printf '%s\n' "$current" | jq \
    --arg now "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    "$filter | .cached_at = \$now" "$@")
  tmp=$(mktemp "${CACHE}.XXXXXX")
  printf '%s\n' "$updated" > "$tmp"
  mv "$tmp" "$CACHE"
  # Each put adds or changes a value, so a size that fails to grow from one
  # writer to the next shows the writer that read a stale cache.
  _trace write "${#current}" "${#updated}"
  _unlock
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

_check_json() {
  local what="$1" want="$2" json="$3"
  printf '%s' "$json" | jq -e "type == \"$want\"" >/dev/null 2>&1 || {
    echo "jw-cache: $what expects a JSON $want, got: $json" >&2
    exit 2
  }
}

# `sprints put` takes either shape. See the comment at the call site.
_check_sprints_json() {
  printf '%s' "$1" | jq -e 'type == "array" or type == "object"' >/dev/null 2>&1 || {
    echo "jw-cache: sprints put expects a JSON array or object, got: $1" >&2
    exit 2
  }
}

# Rejects an unknown role, and a project-scoped role written under a real
# issue type. A sprint field filed under `Story` would resolve for stories and
# miss for every other type, which reads as a cache that keeps going cold.
_check_role() {
  local t="$1" r="$2"
  case " $_FIELD_ROLES " in
    *" $r "*) ;;
    *) echo "jw-cache: unknown field role '$r' (known: $_FIELD_ROLES)" >&2; exit 2 ;;
  esac
  case " $_PROJECT_SCOPED_ROLES " in
    *" $r "*)
      [ "$t" = "*" ] || {
        echo "jw-cache: role '$r' is scoped to the project; use '*' as the issue type" >&2
        exit 2
      }
      ;;
  esac
}

# Reads a role, falling through to the project-scoped `*` entry, then to the
# pre-registry sections. The legacy read keeps an existing cache file working:
# without it every upgraded project would pay one `*all` discovery fetch per
# issue type, which is the cost the registry exists to avoid.
_field_get() {
  local p="$1" t="$2" r="$3" value
  value=$(_read_cache | jq -c -r --arg p "$p" --arg t "$t" --arg r "$r" '
    .fields[$p][$t][$r]? // .fields[$p]["*"][$r]? // empty
  ')
  if [ -n "$value" ] && [ "$value" != "null" ]; then
    printf '%s\n' "$value"
    return 0
  fi
  case "$r" in
    points)
      value=$(_read_cache | jq -c -r --arg p "$p" --arg t "$t" \
        '.story_points_field[$p][$t]? // empty') ;;
    sprint)
      value=$(_read_cache | jq -c -r --arg p "$p" '.sprint_field[$p]? // empty') ;;
    *)
      value="" ;;
  esac
  if [ -z "$value" ] || [ "$value" = "null" ]; then
    exit 1
  fi
  printf '%s\n' "$value"
}

# Resolve the default site from the same cache snapshot as the get or locked write.
_site=""
case "${1:-}/${2:-}" in
  issue-types/*|forget/issue-types)
    if [ "$#" -ge 5 ] && [ "${*: -2:1}" = "--site" ]; then
      _site="${!#}"
      [ -n "$_site" ] || _usage
      set -- "${@:1:$#-2}"
    fi
    ;;
esac
_type_path='def typepath:
  (if $site == "" then .cloud_id else $site end) as $id
  | if ($id // "") == "" then ["project_types",$p]
    else ["site_project_types",$id,$p] end;'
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

  field)
    case "${2:-}" in
      get)
        [ $# -eq 5 ] || _usage
        _check_role "$4" "$5"
        _field_get "$3" "$4" "$5"
        ;;
      put)
        [ $# -eq 6 ] || _usage
        _check_role "$4" "$5"
        _check_json "field put" object "$6"
        _write_cache 'setpath(["fields",$p,$t,$r]; $v)' \
          --arg p "$3" --arg t "$4" --arg r "$5" --argjson v "$6"
        ;;
      ids)
        # The union across every issue type and role, plus the pre-registry
        # sections. A listing skill cannot know the types in its results
        # before it queries, so it requests all of these up front. A role
        # recorded as absent has no id and adds nothing.
        [ $# -eq 3 ] || _usage
        _get_path --arg p "$3" '
          [ (.fields[$p] // {} | .[]? | .[]? | .field_id?),
            (.story_points_field[$p] // {} | .[]? | .field_id?),
            (.sprint_field[$p].field_id?) ]
          | map(select(. != null and . != "")) | unique | .[]
        '
        ;;
      *) _usage ;;
    esac
    ;;

  # points-field and sprint-field predate the role registry. They stay as
  # aliases so the dozen call sites in the skills keep working unchanged.
  points-field)
    case "${2:-}" in
      get)
        [ $# -eq 4 ] || _usage
        _field_get "$3" "$4" points
        ;;
      put)
        [ $# -eq 5 ] || _usage
        _check_json "points-field put" object "$5"
        _write_cache 'setpath(["fields",$p,$t,"points"]; $v)' \
          --arg p "$3" --arg t "$4" --argjson v "$5"
        ;;
      *) _usage ;;
    esac
    ;;

  sprint-field)
    case "${2:-}" in
      get)
        [ $# -eq 3 ] || _usage
        _field_get "$3" '*' sprint
        ;;
      put)
        [ $# -eq 4 ] || _usage
        _check_json "sprint-field put" object "$4"
        _write_cache 'setpath(["fields",$p,"*","sprint"]; $v)' \
          --arg p "$3" --argjson v "$4"
        ;;
      *) _usage ;;
    esac
    ;;

  sprints)
    case "${2:-}" in
      get)
        [ $# -eq 3 ] || _usage
        _get_path -c --arg p "$3" '.sprints[$p] // empty'
        ;;
      put)
        [ $# -eq 4 ] || _usage
        _check_sprints_json "$4"
        # An array is the documented input: the sprint array of one issue, as
        # Jira returned it. A lone object is accepted and stored as a
        # one-entry history, because `sprints active` prints an object and a
        # caller naturally hands that back.
        #
        # This replaces the project's entry rather than merging into it. Every
        # entry of one Jira response agrees with the others about which sprint
        # is active, and that agreement is what makes a cached `state` worth
        # trusting. Merging two responses breaks it: a sprint closed early
        # keeps `state: active` and a future `endDate`, and the freshness bound
        # would not catch it.
        _write_cache '
          setpath(["sprints",$p]; {
            known: (if ($v | type) == "object" then [$v] else $v end),
            refreshed_at: $now
          })
        ' --arg p "$3" --argjson v "$4"
        ;;
      active)
        [ $# -eq 3 ] || _usage
        # Selects on state, not on the date window, and treats endDate only as
        # a freshness bound. endDate is the PLANNED end. A sprint closes when a
        # person clicks, which routinely runs past it — one observed sprint
        # closed 22 hours late. Picking the sprint whose window holds now would
        # therefore report no active sprint during that gap.
        #
        # Past endDate this exits 1, the same as a miss, so the caller
        # rediscovers. state is the only authoritative liveness signal and only
        # Jira has it, so the cache cannot invalidate itself. That costs one
        # query per sprint, at the boundary, and nothing in between.
        #
        # endDate is compared as an instant, not as text. Jira writes it with
        # the board's UTC offset (2026-05-08T17:00:00.000+10:00), and a text
        # compare against a UTC clock is wrong by up to the offset. A value
        # that is not a timestamp reads as a miss, the safe direction.
        _get_path -c --arg p "$3" '
          def epoch:
            capture("^(?<t>[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2})(\\.[0-9]+)?(?<z>Z|[+-][0-9]{2}:?[0-9]{2})$")
            | (.t + "Z" | fromdateiso8601) as $t
            | (if .z == "Z" then 0
               else (if .z[0:1] == "-" then -1 else 1 end)
                    * ((.z[1:3] | tonumber) * 3600 + (.z[-2:] | tonumber) * 60) end) as $off
            | $t - $off;
          (.sprints[$p].known? // [])
          | map(select(.state == "active"))
          | first
          | if . == null then empty
            else . as $sprint
              | ($sprint.endDate // "" | tostring | epoch) as $ends_at
              | if $ends_at > now then $sprint else empty end
            end
        '
        ;;
      *) _usage ;;
    esac
    ;;

  issue)
    case "${2:-}" in
      get)
        [ $# -eq 3 ] || _usage
        _get_path -c --arg k "$3" '.issues[$k] // empty'
        ;;
      put)
        [ $# -eq 4 ] || _usage
        _check_json "issue put" object "$4"
        _write_cache 'setpath(["issues",$k]; $v)' --arg k "$3" --argjson v "$4"
        ;;
      set-status)
        [ $# -eq 4 ] || _usage
        _write_cache 'setpath(["issues",$k,"status"]; $s)' --arg k "$3" --arg s "$4"
        ;;
      set-parent)
        # A root issue (an epic with no parent, or a top-level bug) records
        # parent as null. That is a resolved fact, not a miss — it is what
        # stops the parent-chain walk from re-checking the same issue's
        # parent link on every future close.
        [ $# -eq 4 ] || _usage
        if [ "$4" = "null" ]; then
          _write_cache 'setpath(["issues",$k,"parent"]; null)' --arg k "$3"
        else
          _write_cache 'setpath(["issues",$k,"parent"]; $p)' --arg k "$3" --arg p "$4"
        fi
        ;;
      set-child-status)
        [ $# -eq 5 ] || _usage
        _write_cache 'setpath(["issues",$p,"children",$c]; $s)' \
          --arg p "$3" --arg c "$4" --arg s "$5"
        ;;
      *) _usage ;;
    esac
    ;;

  forget)
    # Invalidation is explicit rather than time-based. A field id essentially
    # never changes, so a TTL would re-fetch on a schedule to find the same
    # answer. What does happen is a write rejecting an id — a renamed field, a
    # changed screen. A caller that sees that calls forget and rediscovers.
    case "${2:-}" in
      field)
        [ $# -eq 5 ] || _usage
        _check_role "$4" "$5"
        # Drops the legacy entry too. Leaving it would let the read-through in
        # _field_get serve the stale value straight back after a forget.
        _write_cache '
          delpaths([["fields",$p,$t,$r]])
          | if $r == "points" then delpaths([["story_points_field",$p,$t]])
            elif $r == "sprint" then delpaths([["sprint_field",$p]])
            else . end
        ' --arg p "$3" --arg t "$4" --arg r "$5"
        ;;
      transition)
        [ $# -ge 3 ] && [ $# -le 4 ] || _usage
        _write_cache '
          if ($t | length) > 0 then delpaths([["transitions",$p,$t]])
          else delpaths([["transitions",$p]]) end
        ' --arg p "$3" --arg t "${4:-}"
        ;;
      sprints)
        [ $# -eq 3 ] || _usage
        _write_cache 'delpaths([["sprints",$p]])' --arg p "$3"
        ;;
      issue)
        [ $# -eq 3 ] || _usage
        _write_cache 'delpaths([["issues",$p]])' --arg p "$3"
        ;;
      issue-types)
        [ $# -eq 3 ] || _usage
        _write_cache "$_type_path"' delpaths([typepath])' --arg site "$_site" --arg p "$3"
        ;;
      *) _usage ;;
    esac
    ;;

  issue-types)
    case "${2:-}" in
      get)
        # One name per line, or the stored array with --json. A miss exits 1.
        if [ $# -eq 3 ]; then
          _get_path --arg site "$_site" --arg p "$3" "$_type_path"' (getpath(typepath).types // empty)[].name'
        elif [ $# -eq 4 ] && [ "$4" = "--json" ]; then
          _get_path -c --arg site "$_site" --arg p "$3" "$_type_path"' getpath(typepath).types // empty'
        else
          _usage
        fi
        ;;
      put)
        [ $# -eq 4 ] || _usage
        _check_json "issue-types put" array "$4"
        # Replaces the project's list, as `sprints put` does: one Jira response
        # is one consistent list, and a merge could keep a type that the project
        # dropped. Every entry needs a name, because the guard compares names.
        printf '%s' "$4" | jq -e '
          length > 0
          and all(.[]; type == "object" and (.name | type == "string" and length > 0))
        ' >/dev/null 2>&1 || {
          echo "jw-cache: issue-types put expects a non-empty JSON array of objects that each have a name, got: $4" >&2
          exit 2
        }
        _write_cache "$_type_path"' setpath(typepath; {types: $v, fetched_at: $now})' --arg site "$_site" \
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
