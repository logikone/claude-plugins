#!/bin/bash
# jw-align.sh — the hierarchy alignment check. No Jira call and no model call.
#
#   jw-align.sh prepare --types FILE --pile FILE... [--ancestors FILE]...
#                                    Turn saved Jira responses into check input
#   jw-align.sh check [--today YYYY-MM-DD] [FILE]
#                                    Read a pile of issues, print the report
#   jw-align.sh merge [--expect NAME=COUNT]... REPORT_FILE...
#                                    Union the reports of several check runs
#
# prepare builds that check input from files that hold the Jira responses as
# saved. A large answer lands in a file, and the model must not copy it by hand.
# Each --pile and --ancestors file holds one page of a search: a whole search
# response, a nodes object, or an array of issues. Each repeats for each page.
# --types holds the issue types, once. A wrapped response gets a default for a
# key that Jira left out because the field was null or empty: parent, duedate,
# and priority become null, labels and issuelinks become [], and an ancestor
# gets a null description. A bare array is the caller's own projection and gets
# no default, so a forgotten key still exits 2 in check. A key on two pages
# counts once, and the first page wins. prepare prints the input of check, makes
# no Jira call, and reads no settings.
#
# The calling skill fetches the data and pipes it in, as it does for
# jw-dor.sh. check reads one JSON object from FILE, or from stdin when FILE is
# absent or "-". The object holds three keys:
#
#   issues     the pile, as an array of {key, fields}
#   ancestors  every container above the pile, with description and updated
#   types      the project's issue types, each with a hierarchyLevel
#
# Each key also takes the wrapped form that the Jira tools return: a nodes
# object, a whole search response, or {issueTypes: [...]} for types.
#
# merge reads the output of one or more check runs, each over a chunk of one
# pile, and prints the report that check would print for the whole pile. It
# unions the issues and cards by key, ranks the union again, and recomputes the
# summary and the warning. The reports must agree on their meta, so every chunk
# run needs the same ancestors, types, settings, and --today. An issue in two
# chunks counts once, and two entries for one key must match. Each --expect
# gives a count that the caller got from the server: total, no_parent (issues
# with no parent), or priority:<name>. A count that differs exits 3.
#
# The report is a pure function of that input, the hierarchy settings from
# jw-config.sh, and the date. --today pins the date. The default is the system
# date. The program lives in jw-align.jq. Both subcommands print with
# `jq -S -c`, so the bytes never depend on how an object was built.
#
# Exit codes:
#   0  a report was printed
#   2  a usage error, input that cannot be read, or settings that are invalid
#   3  a retryable failure. Stdout holds {"error": <name>, ...} and stderr holds
#      one line. The caller fetches again and runs once more. The names are
#      missing_ancestors (check), conflicting_issues, conflicting_cards, and
#      expect_mismatch (merge).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG="$SCRIPT_DIR/jw-config.sh"
PROGRAM="$SCRIPT_DIR/jw-align.jq"

DATE_RE='^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$'

usage() {
  echo "usage: jw-align.sh prepare --types FILE --pile FILE... [--ancestors FILE]..." >&2
  echo "       jw-align.sh check [--today YYYY-MM-DD] [FILE]" >&2
  echo "       jw-align.sh merge [--expect NAME=COUNT]... REPORT_FILE..." >&2
  exit 2
}

# calendar_ok YYYY-MM-DD: succeed when the day exists in that month. The date
# pattern alone accepts 2026-02-30.
calendar_ok() {
  local y=$((10#${1:0:4})) m=$((10#${1:5:2})) d=$((10#${1:8:2})) dim
  case "$m" in
    4|6|9|11) dim=30 ;;
    2)
      if { [ $((y % 4)) -eq 0 ] && [ $((y % 100)) -ne 0 ]; } || [ $((y % 400)) -eq 0 ]; then
        dim=29
      else
        dim=28
      fi
      ;;
    *) dim=31 ;;
  esac
  [ "$d" -le "$dim" ]
}

# run_program <mode> <today> <cfg> <expect> <input>: run jw-align.jq on the input
# text and map the result to the exit codes above. A program error that starts
# with "jw-align: " is bad input and exits 2. A result with an error key exits 3.
run_program() {
  local mode="$1" today="$2" hier="$3" expect="$4" input="$5" out rc errf msg
  errf=$(mktemp)
  set +e
  out=$(printf '%s' "$input" \
    | jq -S -c -s -L "$SCRIPT_DIR" --argjson cfg "$hier" --arg today "$today" --arg mode "$mode" \
        --argjson expect "$expect" -f "$PROGRAM" 2>"$errf")
  rc=$?
  set -e
  if [ "$rc" -ne 0 ]; then
    msg=$(sed -n 's/^jq: error (at [^)]*): jw-align: /jw-align.sh: /p' "$errf" | head -n 1)
    if [ -z "$msg" ]; then
      if [ "$rc" -eq 2 ]; then
        msg="jw-align.sh: the input is not valid JSON"
      else
        msg="jw-align.sh: internal error: $(head -n 1 "$errf")"
      fi
    fi
    rm -f "$errf"
    echo "$msg" >&2
    exit 2
  fi
  rm -f "$errf"
  printf '%s\n' "$out"
  if printf '%s' "$out" | jq -e 'has("error")' >/dev/null 2>&1; then
    printf '%s' "$out" | jq -r '
      "jw-align.sh: \(.error): "
      + (if has("mismatches")
         then (.mismatches | map("\(.name) expected \(.expected), counted \(.actual)") | join("; "))
         else ((.keys // []) | join(", ")) end)' >&2
    exit 3
  fi
}

# tag_file <kind> <file>: print each JSON value in the file as {kind, data}.
# A file that is missing, not JSON, or empty exits 2, because a page that vanishes
# without a word would leave a hole in the pile.
tag_file() {
  local kind="$1" f="$2" out
  [ -r "$f" ] || { echo "jw-align.sh: cannot read $f" >&2; exit 2; }
  out=$(jq -c --arg k "$kind" '{kind: $k, data: .}' "$f" 2>/dev/null) \
    || { echo "jw-align.sh: $f is not valid JSON" >&2; exit 2; }
  [ -n "$out" ] || { echo "jw-align.sh: $f is empty" >&2; exit 2; }
  printf '%s\n' "$out"
}

cmd_prepare() {
  local types="" piles=() ancs=() input="" tagged f

  while [ $# -gt 0 ]; do
    case "$1" in
      --types|--pile|--ancestors)
        [ $# -ge 2 ] || { echo "jw-align.sh: $1 needs a file" >&2; exit 2; }
        case "$1" in
          --types)
            [ -z "$types" ] || { echo "jw-align.sh: --types is given twice" >&2; exit 2; }
            types="$2" ;;
          --pile) piles+=("$2") ;;
          --ancestors) ancs+=("$2") ;;
        esac
        shift 2
        ;;
      -*) echo "jw-align.sh: unknown flag $1" >&2; exit 2 ;;
      *) echo "jw-align.sh: prepare takes flags only, got $1" >&2; exit 2 ;;
    esac
  done

  [ -n "$types" ] || { echo "jw-align.sh: prepare needs --types FILE" >&2; exit 2; }
  [ "${#piles[@]}" -gt 0 ] || { echo "jw-align.sh: prepare needs --pile FILE" >&2; exit 2; }

  tagged=$(tag_file types "$types")
  input+="$tagged"$'\n'
  for f in "${piles[@]}"; do
    tagged=$(tag_file pile "$f")
    input+="$tagged"$'\n'
  done
  for f in ${ancs[@]+"${ancs[@]}"}; do
    tagged=$(tag_file ancestors "$f")
    input+="$tagged"$'\n'
  done

  run_program prepare "" '{}' '{}' "$input"
}

cmd_check() {
  local today="" file="" input hier

  while [ $# -gt 0 ]; do
    case "$1" in
      --today)
        [ $# -ge 2 ] || { echo "jw-align.sh: --today needs a date" >&2; exit 2; }
        today="$2"
        shift 2
        ;;
      -) file=-; shift ;;
      -*) echo "jw-align.sh: unknown flag $1" >&2; exit 2 ;;
      *) file="$1"; shift ;;
    esac
  done

  if [ -n "$today" ]; then
    [[ "$today" =~ $DATE_RE ]] && calendar_ok "$today" \
      || { echo "jw-align.sh: --today must be a calendar date, YYYY-MM-DD, got '$today'" >&2; exit 2; }
  else
    today=$(date +%Y-%m-%d)
  fi

  if [ -n "$file" ] && [ "$file" != - ]; then
    [ -r "$file" ] || { echo "jw-align.sh: cannot read $file" >&2; exit 2; }
    input=$(cat "$file")
  else
    input=$(cat)
  fi

  hier=$(bash "$CONFIG" hierarchy)
  run_program check "$today" "$hier" '{}' "$input"
}

cmd_merge() {
  local expect='{}' files=() spec name count f input
  local re='^(total|no_parent|priority:.+)=([0-9]+)$'

  while [ $# -gt 0 ]; do
    case "$1" in
      --expect)
        [ $# -ge 2 ] || { echo "jw-align.sh: --expect needs NAME=COUNT" >&2; exit 2; }
        spec="$2"
        [[ "$spec" =~ $re ]] || {
          echo "jw-align.sh: --expect takes NAME=COUNT, with NAME total, no_parent, or priority:<name>. Got '$spec'" >&2
          exit 2
        }
        # The count follows the last equals sign, so a priority name may hold one.
        name="${spec%=*}"
        count=$((10#${spec##*=}))
        if printf '%s' "$expect" | jq -e --arg n "$name" 'has($n)' >/dev/null; then
          echo "jw-align.sh: --expect $name is given twice" >&2
          exit 2
        fi
        expect=$(printf '%s' "$expect" | jq -c --arg n "$name" --argjson c "$count" '. + {($n): $c}')
        shift 2
        ;;
      -*) echo "jw-align.sh: unknown flag $1" >&2; exit 2 ;;
      *) files+=("$1"); shift ;;
    esac
  done

  [ "${#files[@]}" -gt 0 ] || { echo "jw-align.sh: merge needs at least one report file" >&2; usage; }
  for f in "${files[@]}"; do
    [ -r "$f" ] || { echo "jw-align.sh: cannot read $f" >&2; exit 2; }
  done
  input=$(cat "${files[@]}")

  # The reports carry their own settings and date, so merge reads no config.
  run_program merge "" '{}' "$expect" "$input"
}

case "${1:-}" in
  prepare) shift; cmd_prepare "$@" ;;
  check) shift; cmd_check "$@" ;;
  merge) shift; cmd_merge "$@" ;;
  *) usage ;;
esac
