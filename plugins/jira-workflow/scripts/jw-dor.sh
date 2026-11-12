#!/bin/bash
# jw-dor.sh — Definition of Ready check for one Jira issue. No model call.
#
#   jw-dor.sh check [--fetched all] [--omitted-is-unset] [--accept acceptance_criteria] [FILE]
#                                            Read an issue, print the gap report
#   jw-dor.sh fields <project>               Print the fields array for the fetch
#
# check reads one issue as {"key": ..., "fields": {...}} from FILE, or from
# stdin when FILE is absent or "-". It also takes the getJiraIssue response
# as is: {"issues": {"nodes": [issue]}}. fields must carry summary, description,
# status, issuetype (name and hierarchyLevel), assignee, and each custom field
# the criteria read. `fields <project>` prints exactly that list for the
# getJiraIssue call.
#
# The V2 connector returns a custom field under fields.customFields, by label, as
# {id, value}, and the script lifts each one to fields.<id>. The V2 connector also
# omits a requested field that has no value, so an absent field and an unset field
# look alike. With --omitted-is-unset the script reads a field that the cache names
# and the issue lacks as unset, and reports a gap. Without it, such a field is not
# evaluable, because the caller may not have requested it. A caller on the V2
# connector passes the flag, since it always requests the fields of `fields`.
#
# The script resolves the scale, the stance, require_epic_link, and the cached
# field ids itself, from the project in the issue key and the issue type, with
# jw-config.sh, jw-cache.sh, and jw-resolve.sh. It never writes the cache. A
# fallback find comes back in `discovered`, and the caller records it.
#
# The report keeps the shape jira-start, jira-quality, and jira-work read:
# issue_key, summary, overall, agile_stance, gaps[] (criterion, severity,
# message, fixable, fix_hint), ready_count, total_criteria, skipped_criteria[],
# notes[]. It adds issue_type, resolved, needs_full_fetch, and discovered.
#
# The label match for acceptance criteria is strict on purpose. An acceptance
# criteria gap on a non-empty description carries second_opinion: true. The
# caller reads the text, and when it holds explicit, testable criteria in a form
# the match missed, runs the check again with --accept acceptance_criteria. The
# script then counts that criterion as a pass and says so in notes[]. Only that
# criterion can be accepted, and an empty description cannot.
#
# Exit codes:
#   0  a report was printed
#   2  usage error, an unreadable issue, or a config the skills cannot read
#   3  a partial report was printed: a cache miss and no candidate field on the
#      issue, so the criterion cannot be evaluated. Fetch with fields ["*all"]
#      and run again with --fetched all. A partial report has overall null.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CACHE="$SCRIPT_DIR/jw-cache.sh"
CONFIG="$SCRIPT_DIR/jw-config.sh"
RESOLVE="$SCRIPT_DIR/jw-resolve.sh"
PROGRAM="$SCRIPT_DIR/jw-dor.jq"

usage() {
  echo "usage: jw-dor.sh check [--fetched all] [--omitted-is-unset] [--accept acceptance_criteria] [FILE]" >&2
  echo "       jw-dor.sh fields <project>" >&2
  exit 2
}

# config_get <var> <key> <project> <default>: set var to the resolved value.
# Exit 1 is an unset key and takes the default. Exit 2 is a config the skills
# cannot read, and it stops the check: a report under the wrong stance would
# pass a gate the team set.
config_get() {
  local __var="$1" key="$2" project="$3" default="$4" out rc
  set +e
  out=$(bash "$CONFIG" get "$key" "$project")
  rc=$?
  set -e
  case "$rc" in
    0) ;;
    1) out="$default" ;;
    *) exit "$rc" ;;
  esac
  printf -v "$__var" '%s' "$out"
}

cmd_fields() {
  [ $# -eq 1 ] || usage
  local project="$1" ids rc
  set +e
  ids=$(bash "$CACHE" field ids "$project")
  rc=$?
  set -e
  case "$rc" in
    0)
      jq -nc --arg ids "$ids" '
        (["summary", "description", "status", "issuetype", "assignee", "parent"]
         + ($ids | split("\n") | map(select(length > 0))))
        | reduce .[] as $x ([]; if any(.[]; . == $x) then . else . + [$x] end)'
      ;;
    1) echo '["*all"]' ;;
    *) exit "$rc" ;;
  esac
}

cmd_check() {
  local fetched="" accept="" omitted=no file="" issue key type project res stance epic report rc re

  while [ $# -gt 0 ]; do
    case "$1" in
      --fetched)
        if [ $# -lt 2 ] || [ "$2" != all ]; then
          echo "jw-dor.sh: --fetched takes only: all" >&2
          exit 2
        fi
        fetched=all
        shift 2
        ;;
      --omitted-is-unset) omitted=yes; shift ;;
      --accept)
        if [ $# -lt 2 ] || [ "$2" != acceptance_criteria ]; then
          echo "jw-dor.sh: --accept takes only: acceptance_criteria" >&2
          exit 2
        fi
        accept=acceptance_criteria
        shift 2
        ;;
      -) file=-; shift ;;
      -*) echo "jw-dor.sh: unknown flag $1" >&2; exit 2 ;;
      *) file="$1"; shift ;;
    esac
  done

  if [ -n "$file" ] && [ "$file" != - ]; then
    [ -r "$file" ] || { echo "jw-dor.sh: cannot read $file" >&2; exit 2; }
    issue=$(cat "$file")
  else
    issue=$(cat)
  fi

  # getJiraIssue wraps its issue as {issues:{nodes:[issue]}}. Take the node, so
  # a caller can pipe the response through unchanged.
  issue=$(printf '%s' "$issue" \
    | jq -c 'if (.issues.nodes? | type) == "array" then .issues.nodes[0] else . end' 2>/dev/null) \
    || { echo "jw-dor.sh: input is not JSON" >&2; exit 2; }
  # The V2 connector files a custom field under fields.customFields, by label, as {id, value}.
  # Lift each one to fields.<id>, where the criteria look for it.
  issue=$(printf '%s' "$issue" | jq -c '
    if (.fields | type) == "object" and (.fields.customFields | type) == "object"
    then .fields += ([.fields.customFields[] | select(type == "object" and (.id | type) == "string") | {key: .id, value: .value}] | from_entries)
    else . end' 2>/dev/null) \
    || { echo "jw-dor.sh: input is not JSON" >&2; exit 2; }
  printf '%s' "$issue" \
    | jq -e 'type == "object" and (.fields | type == "object")' >/dev/null 2>&1 \
    || { echo "jw-dor.sh: input must be one issue object with a fields object" >&2; exit 2; }

  key=$(printf '%s' "$issue" | jq -r '.key // ""')
  re='^[A-Za-z][A-Za-z0-9_]*-[0-9]+$'
  [[ "$key" =~ $re ]] || { echo "jw-dor.sh: issue key '$key' has no project prefix" >&2; exit 2; }
  project="${key%%-*}"

  type=$(printf '%s' "$issue" | jq -r '.fields.issuetype.name // ""')
  [ -n "$type" ] || { echo "jw-dor.sh: the issue has no fields.issuetype.name" >&2; exit 2; }

  set +e
  res=$(bash "$RESOLVE" "$project" "$type" --no-sprint)
  rc=$?
  set -e
  [ "$rc" -eq 0 ] || exit "$rc"

  config_get stance agile_stance "$project" pragmatic
  config_get epic require_epic_link "$project" true

  report=$(printf '%s' "$issue" | jq -c \
    --argjson res "$res" --arg stance "$stance" \
    --arg epic_required "$epic" --arg fetched "$fetched" --arg accept "$accept" --arg omitted "$omitted" \
    -f "$PROGRAM")
  printf '%s\n' "$report"

  if [ "$(printf '%s' "$report" | jq -r '.needs_full_fetch')" = true ]; then
    exit 3
  fi
}

case "${1:-}" in
  check) shift; cmd_check "$@" ;;
  fields) shift; cmd_fields "$@" ;;
  *) usage ;;
esac
