#!/bin/bash
# jw-review.sh — the hierarchy review. No Jira call and no model call.
#
#   jw-review.sh queries --types FILE [--project KEY]
#                                    Print the fetch plan, one JSON line per query
#   jw-review.sh queries --probe-from PREPARED_INPUT
#                                    Print the fetch plan for the probe queries
#   jw-review.sh pages COUNT         Print the page bound for a query of COUNT issues
#   jw-review.sh check [--today YYYY-MM-DD] [--expect NAME=N]... [FILE]
#                                    Read prepared input, print the report
#   jw-review.sh digest REPORT       Print the compact text that the skill judges
#   jw-review.sh plan --report FILE --proposals FILE [--format json|md]
#                                    Check the proposals and print the plan
#   jw-review.sh paginate --state FILE [--expect-count N] PAGE_FILE
#                                    Read one saved page, and say whether the fetch is done
#   jw-review.sh prepare --types FILE --containers FILE... --children FILE...
#                        [--recent-closed FILE...] [--probe FILE...]
#                                    Turn saved Jira responses into check input
#
# The calling skill or subagent fetches the data, and these commands turn it into
# rules. The report is a pure function of the saved Jira data, the hierarchy
# settings from jw-config.sh, and the date. Every command prints with `jq -S -c`,
# so the bytes never depend on how an object was built. The program lives in
# jw-review.jq. This script follows jw-align.sh: files in, JSON out.
#
# queries prints the exact calls to make. Each query has two lines: a count line
# (searchResultMode count) and a pages line. The count line comes first, because
# its answer sets the page bound. Each line holds name, kind, tool, jql, fields,
# maxResults, and save. The save value of a pages line holds {page}, which the
# caller replaces with the page number from 1. With no type above the Epic level,
# queries prints {"applies":false} and nothing else.
#
# queries --probe-from reads the output of prepare. It selects every open
# container that has no open child, in key order, 100 to a query. It prints
# nothing when no container qualifies.
#
# pages prints ceil(COUNT / 50) + 2. A fetch that needs more pages than that has
# not ended, so the caller stops and reports the query.
#
# prepare builds the input of check from files that hold the Jira responses as
# saved. A large answer lands in a file, and the model must not copy it by hand.
# Each --containers, --children, --recent-closed, and --probe file holds one page
# of a search: a whole search response, a nodes object, or an array of issues. Each
# flag repeats for each page. --types holds the issue types, once. A wrapped
# response gets a default for each key that Jira left out because the field was
# null or empty. A bare array is the caller's own projection and gets none, so a
# forgotten key still stops check. A key on two pages counts once, and the first
# page wins. prepare prints {types, containers, children, recent_closed, probe},
# makes no Jira call, and reads no settings.
#
# check reads the output of prepare from FILE, or from stdin when FILE is absent or
# "-". Each --expect gives a count that the caller got from the server: containers,
# children, recent_closed, or probe. A count that differs from the records held
# exits 2 at once, and the message names every query that differs. check runs the
# rules and prints the report. It is a pure function of that input, the hierarchy
# settings from jw-config.sh, and the date. --today pins the date. The default is the
# system date.
#
# digest reads a report from check and prints plain text, tab separated, in seven
# sections: act, notice, orphans, no-parent, catch-all-hints, candidate-text, and
# containers. It lists every finding, orphan, catch-all, hint, candidate, and open
# container once, with each summary and each description whole. The container list is
# the set of parents that a proposal can name. No limit applies. The size goes to
# stderr as one line.
#
# plan reads a report from check and the proposals that the skill wrote, a JSON list.
# It checks each proposal against the report and the closed action vocabulary, sorts the
# proposals by kind, first evidence key, and title, and gives them the ids P1 to Pn. The
# same proposals in any order give the same plan. A proposal that the report or the
# vocabulary does not support exits 2, and the message names it. The plan lists the act
# findings that no proposal cites. --format md prints the plan as a document.
#
# paginate reads one saved page of a search and keeps the paging state in the state file,
# which it creates on the first page. It prints {done, cursor, pages, bound}. done is true
# when the page says that no page follows. The cursor is the one to ask for next. bound is
# ceil(N / 50) + 2 when --expect-count gives the server count N. A fetch that does not end
# stops here. Each of three cases exits 3, prints {"error": NAME, ...} on stdout, and
# prints one line on stderr that names the state file:
#   cursor_repeat  the cursor that this page offers came back from an earlier page
#   no_new_keys    this page adds no new issue key and promises another page
#   page_bound     the page count passes the bound
# The state file is updated in each case, so it shows how far the fetch went.
#
# Exit codes:
#   0  the output was printed
#   2  a usage error, or input that cannot be read
#   3  paginate stopped a fetch that does not end
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG="$SCRIPT_DIR/jw-config.sh"
PROGRAM="$SCRIPT_DIR/jw-review.jq"

# The page size of every search. jw-review.jq holds the same number as maxResults.
PAGE_SIZE=50

DATE_RE='^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$'

usage() {
  echo "usage: jw-review.sh queries --types FILE [--project KEY]" >&2
  echo "       jw-review.sh queries --probe-from PREPARED_INPUT" >&2
  echo "       jw-review.sh pages COUNT" >&2
  echo "       jw-review.sh digest REPORT" >&2
  echo "       jw-review.sh plan --report FILE --proposals FILE [--format json|md]" >&2
  echo "       jw-review.sh paginate --state FILE [--expect-count N] PAGE_FILE" >&2
  echo "       jw-review.sh check [--today YYYY-MM-DD] [--expect NAME=N]... [FILE]" >&2
  echo "       jw-review.sh prepare --types FILE --containers FILE... --children FILE... [--recent-closed FILE...] [--probe FILE...]" >&2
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

# run_program <mode> <cfg> <project> <today> <expect> <input> [format]: run jw-review.jq on the input text and
# map the result to the exit codes above. A program error that starts with
# "jw-review: " is bad input and exits 2.
run_program() {
  local mode="$1" hier="$2" project="$3" today="$4" expect="$5" input="$6" format="${7:-json}" out rc errf msg
  # The digest and the md plan are text. Every other output is compact JSON with sorted keys.
  local flags="-S -c"
  { [ "$mode" = digest ] || { [ "$mode" = plan ] && [ "$format" = md ]; }; } && flags="-r"
  errf=$(mktemp)
  set +e
  # shellcheck disable=SC2086
  out=$(printf '%s' "$input" \
    | jq $flags -s -L "$SCRIPT_DIR" --argjson cfg "$hier" --arg project "$project" --arg mode "$mode" \
        --arg today "$today" --argjson expect "$expect" --arg format "$format" \
        -f "$PROGRAM" 2>"$errf")
  rc=$?
  set -e
  if [ "$rc" -ne 0 ]; then
    msg=$(sed -n 's/^jq: error (at [^)]*): jw-review: /jw-review.sh: /p' "$errf" | head -n 1)
    if [ -z "$msg" ]; then
      if [ "$rc" -eq 2 ]; then
        msg="jw-review.sh: the input is not valid JSON"
      else
        msg="jw-review.sh: internal error: $(head -n 1 "$errf")"
      fi
    fi
    rm -f "$errf"
    echo "$msg" >&2
    exit 2
  fi
  rm -f "$errf"
  [ -z "$out" ] || printf '%s\n' "$out"
}

# tag_file <kind> <file>: print each JSON value in the file as {kind, data}. A file
# that is missing, not JSON, or empty exits 2, because a page that vanishes without
# a word would leave a hole in the data.
tag_file() {
  local kind="$1" f="$2" out
  [ -r "$f" ] || { echo "jw-review.sh: cannot read $f" >&2; exit 2; }
  out=$(jq -c --arg k "$kind" '{kind: $k, data: .}' "$f" 2>/dev/null) \
    || { echo "jw-review.sh: $f is not valid JSON" >&2; exit 2; }
  [ -n "$out" ] || { echo "jw-review.sh: $f is empty" >&2; exit 2; }
  printf '%s\n' "$out"
}

cmd_queries() {
  local types="" probe="" project="" hier='{}' input

  while [ $# -gt 0 ]; do
    case "$1" in
      --types|--probe-from|--project)
        [ $# -ge 2 ] || { echo "jw-review.sh: $1 needs a value" >&2; exit 2; }
        case "$1" in
          --types)
            [ -z "$types" ] || { echo "jw-review.sh: --types is given twice" >&2; exit 2; }
            types="$2" ;;
          --probe-from)
            [ -z "$probe" ] || { echo "jw-review.sh: --probe-from is given twice" >&2; exit 2; }
            probe="$2" ;;
          --project) project="$2" ;;
        esac
        shift 2
        ;;
      -*) echo "jw-review.sh: unknown flag $1" >&2; exit 2 ;;
      *) echo "jw-review.sh: queries takes flags only, got $1" >&2; exit 2 ;;
    esac
  done

  if [ -n "$types" ] && [ -n "$probe" ]; then
    echo "jw-review.sh: --types and --probe-from do not go together" >&2
    exit 2
  fi

  if [ -n "$probe" ]; then
    input=$(tag_file prepared "$probe")
    run_program probe '{}' '' '' '{}' "$input"
    return
  fi

  [ -n "$types" ] || { echo "jw-review.sh: queries needs --types FILE or --probe-from FILE" >&2; exit 2; }
  if [ -z "$project" ]; then
    project=$(bash "$CONFIG" get default_project)
  fi
  [[ "$project" =~ ^[A-Za-z][A-Za-z0-9_]*$ ]] \
    || { echo "jw-review.sh: '$project' is not a Jira project key" >&2; exit 2; }
  input=$(tag_file types "$types")
  hier=$(bash "$CONFIG" hierarchy)
  run_program queries "$hier" "$project" '' '{}' "$input"
}

cmd_prepare() {
  local types="" conts=() kids=() recs=() probes=() input="" tagged f

  while [ $# -gt 0 ]; do
    case "$1" in
      --types|--containers|--children|--recent-closed|--probe)
        [ $# -ge 2 ] || { echo "jw-review.sh: $1 needs a file" >&2; exit 2; }
        case "$1" in
          --types)
            [ -z "$types" ] || { echo "jw-review.sh: --types is given twice" >&2; exit 2; }
            types="$2" ;;
          --containers) conts+=("$2") ;;
          --children) kids+=("$2") ;;
          --recent-closed) recs+=("$2") ;;
          --probe) probes+=("$2") ;;
        esac
        shift 2
        ;;
      -*) echo "jw-review.sh: unknown flag $1" >&2; exit 2 ;;
      *) echo "jw-review.sh: prepare takes flags only, got $1" >&2; exit 2 ;;
    esac
  done

  [ -n "$types" ] || { echo "jw-review.sh: prepare needs --types FILE" >&2; exit 2; }
  [ "${#conts[@]}" -gt 0 ] || { echo "jw-review.sh: prepare needs --containers FILE" >&2; exit 2; }
  [ "${#kids[@]}" -gt 0 ] || { echo "jw-review.sh: prepare needs --children FILE" >&2; exit 2; }

  tagged=$(tag_file types "$types")
  input+="$tagged"$'\n'
  for f in "${conts[@]}"; do
    tagged=$(tag_file containers "$f")
    input+="$tagged"$'\n'
  done
  for f in "${kids[@]}"; do
    tagged=$(tag_file children "$f")
    input+="$tagged"$'\n'
  done
  for f in ${recs[@]+"${recs[@]}"}; do
    tagged=$(tag_file recent_closed "$f")
    input+="$tagged"$'\n'
  done
  for f in ${probes[@]+"${probes[@]}"}; do
    tagged=$(tag_file probe "$f")
    input+="$tagged"$'\n'
  done

  run_program prepare '{}' '' '' '{}' "$input"
}

cmd_check() {
  local today="" file="" expect='{}' spec name count input hier
  local re='^(containers|children|recent_closed|probe)=([0-9]{1,12})$'

  while [ $# -gt 0 ]; do
    case "$1" in
      --today)
        [ $# -ge 2 ] || { echo "jw-review.sh: --today needs a date" >&2; exit 2; }
        today="$2"
        shift 2
        ;;
      --expect)
        [ $# -ge 2 ] || { echo "jw-review.sh: --expect needs NAME=N" >&2; exit 2; }
        spec="$2"
        [[ "$spec" =~ $re ]] || {
          echo "jw-review.sh: --expect takes NAME=N, with NAME containers, children, recent_closed, or probe. Got '$spec'" >&2
          exit 2
        }
        name="${spec%=*}"
        count=$((10#${spec##*=}))
        if printf '%s' "$expect" | jq -e --arg n "$name" 'has($n)' >/dev/null; then
          echo "jw-review.sh: --expect $name is given twice" >&2
          exit 2
        fi
        expect=$(printf '%s' "$expect" | jq -c --arg n "$name" --argjson c "$count" '. + {($n): $c}')
        shift 2
        ;;
      -) file=-; shift ;;
      -*) echo "jw-review.sh: unknown flag $1" >&2; exit 2 ;;
      *) file="$1"; shift ;;
    esac
  done

  if [ -n "$today" ]; then
    [[ "$today" =~ $DATE_RE ]] && calendar_ok "$today" \
      || { echo "jw-review.sh: --today must be a calendar date, YYYY-MM-DD, got '$today'" >&2; exit 2; }
  else
    today=$(date +%Y-%m-%d)
  fi

  if [ -n "$file" ] && [ "$file" != - ]; then
    [ -r "$file" ] || { echo "jw-review.sh: cannot read $file" >&2; exit 2; }
    input=$(cat "$file")
  else
    input=$(cat)
  fi

  hier=$(bash "$CONFIG" hierarchy)
  run_program check "$hier" '' "$today" "$expect" "$input"
}

cmd_digest() {
  local file="" input out
  while [ $# -gt 0 ]; do
    case "$1" in
      -*) echo "jw-review.sh: unknown flag $1" >&2; exit 2 ;;
      *)
        [ -z "$file" ] || { echo "jw-review.sh: digest takes one report file" >&2; exit 2; }
        file="$1"; shift ;;
    esac
  done
  [ -n "$file" ] || usage
  [ -r "$file" ] || { echo "jw-review.sh: cannot read $file" >&2; exit 2; }
  input=$(cat "$file")
  out=$(run_program digest '{}' '' '' '{}' "$input")
  printf '%s\n' "$out"
  echo "jw-review.sh: digest: $(printf '%s\n' "$out" | wc -c | tr -d ' ') bytes, $(printf '%s\n' "$out" | wc -l | tr -d ' ') lines" >&2
}

cmd_plan() {
  local report="" proposals="" format=json input

  while [ $# -gt 0 ]; do
    case "$1" in
      --report|--proposals|--format)
        [ $# -ge 2 ] || { echo "jw-review.sh: $1 needs a value" >&2; exit 2; }
        case "$1" in
          --report)
            [ -z "$report" ] || { echo "jw-review.sh: --report is given twice" >&2; exit 2; }
            report="$2" ;;
          --proposals)
            [ -z "$proposals" ] || { echo "jw-review.sh: --proposals is given twice" >&2; exit 2; }
            proposals="$2" ;;
          --format) format="$2" ;;
        esac
        shift 2
        ;;
      -*) echo "jw-review.sh: unknown flag $1" >&2; exit 2 ;;
      *) echo "jw-review.sh: plan takes flags only, got $1" >&2; exit 2 ;;
    esac
  done

  [ -n "$report" ] || { echo "jw-review.sh: plan needs --report FILE" >&2; exit 2; }
  [ -n "$proposals" ] || { echo "jw-review.sh: plan needs --proposals FILE" >&2; exit 2; }
  case "$format" in
    json|md) ;;
    *) echo "jw-review.sh: --format takes json or md, got '$format'" >&2; exit 2 ;;
  esac

  input=$(tag_file report "$report")$'\n'$(tag_file proposals "$proposals")
  run_program plan '{}' '' '' '{}' "$input" "$format"
}

cmd_paginate() {
  local state="" count="" page="" input expect='{}' out tmp err

  while [ $# -gt 0 ]; do
    case "$1" in
      --state|--expect-count)
        [ $# -ge 2 ] || { echo "jw-review.sh: $1 needs a value" >&2; exit 2; }
        case "$1" in
          --state) state="$2" ;;
          --expect-count)
            [[ "$2" =~ ^[0-9]{1,12}$ ]] \
              || { echo "jw-review.sh: --expect-count needs a whole number of at most 12 digits, got '$2'" >&2; exit 2; }
            count=$((10#$2)) ;;
        esac
        shift 2
        ;;
      -*) echo "jw-review.sh: unknown flag $1" >&2; exit 2 ;;
      *)
        [ -z "$page" ] || { echo "jw-review.sh: paginate takes one page file" >&2; exit 2; }
        page="$1"; shift ;;
    esac
  done

  [ -n "$state" ] || { echo "jw-review.sh: paginate needs --state FILE" >&2; exit 2; }
  [ -n "$page" ] || { echo "jw-review.sh: paginate needs a page file" >&2; exit 2; }
  [ -z "$count" ] || expect=$(jq -nc --argjson c "$count" '{count: $c}')

  input=""
  if [ -e "$state" ]; then
    input=$(tag_file state "$state")$'\n'
  fi
  input+=$(tag_file page "$page")

  out=$(run_program paginate '{}' '' '' "$expect" "$input")

  # Write the new state in one move, so a stop in the middle leaves the old file whole.
  tmp=$(mktemp "${state}.XXXXXX")
  printf '%s\n' "$out" | jq -c '.state' > "$tmp"
  mv "$tmp" "$state"

  printf '%s\n' "$out" | jq -S -c '.result'
  err=$(printf '%s\n' "$out" | jq -r '.result.error // empty')
  if [ -n "$err" ]; then
    echo "jw-review.sh: $err: $state: page $(printf '%s\n' "$out" | jq -r '.result.pages'), bound $(printf '%s\n' "$out" | jq -r '.result.bound // "none"')" >&2
    exit 3
  fi
}

cmd_pages() {
  [ $# -eq 1 ] || usage
  # At most 12 digits keep the arithmetic far from overflow. The 10# prefix stops
  # bash from reading a leading zero as octal.
  [[ "$1" =~ ^[0-9]{1,12}$ ]] \
    || { echo "jw-review.sh: pages needs a count of at most 12 digits, got '$1'" >&2; exit 2; }
  echo $(( (10#$1 + PAGE_SIZE - 1) / PAGE_SIZE + 2 ))
}

case "${1:-}" in
  queries) shift; cmd_queries "$@" ;;
  pages) shift; cmd_pages "$@" ;;
  prepare) shift; cmd_prepare "$@" ;;
  check) shift; cmd_check "$@" ;;
  digest) shift; cmd_digest "$@" ;;
  plan) shift; cmd_plan "$@" ;;
  paginate) shift; cmd_paginate "$@" ;;
  *) usage ;;
esac
