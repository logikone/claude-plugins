#!/bin/bash
# jw-align.sh — the hierarchy alignment check. No Jira call and no model call.
#
#   jw-align.sh check [--today YYYY-MM-DD] [FILE]
#                                    Read a pile of issues, print the report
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
# The report is a pure function of that input, the hierarchy settings from
# jw-config.sh, and the date. --today pins the date. The default is the system
# date. The program lives in jw-align.jq. Both subcommands print with
# `jq -S -c`, so the bytes never depend on how an object was built.
#
# Exit codes:
#   0  a report was printed
#   2  a usage error, input that cannot be read, or settings that are invalid
#   3  a retryable failure. Stdout holds {"error": <name>, ...} and stderr holds
#      one line. The caller fetches again and runs once more.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG="$SCRIPT_DIR/jw-config.sh"
PROGRAM="$SCRIPT_DIR/jw-align.jq"

DATE_RE='^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$'

usage() {
  echo "usage: jw-align.sh check [--today YYYY-MM-DD] [FILE]" >&2
  exit 2
}

# run_program <mode> <today> <input>: run jw-align.jq on the input text and map
# the result to the exit codes above. A program error that starts with
# "jw-align: " is bad input and exits 2. A result with an error key exits 3.
run_program() {
  local mode="$1" today="$2" input="$3" hier out rc errf msg
  hier=$(bash "$CONFIG" hierarchy)
  errf=$(mktemp)
  set +e
  out=$(printf '%s' "$input" \
    | jq -S -c -s --argjson cfg "$hier" --arg today "$today" --arg mode "$mode" \
        -f "$PROGRAM" 2>"$errf")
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
    printf '%s' "$out" | jq -r '"jw-align.sh: \(.error): \((.keys // []) | join(", "))"' >&2
    exit 3
  fi
}

cmd_check() {
  local today="" file="" input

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
    [[ "$today" =~ $DATE_RE ]] || { echo "jw-align.sh: --today must be YYYY-MM-DD, got '$today'" >&2; exit 2; }
  else
    today=$(date +%Y-%m-%d)
  fi

  if [ -n "$file" ] && [ "$file" != - ]; then
    [ -r "$file" ] || { echo "jw-align.sh: cannot read $file" >&2; exit 2; }
    input=$(cat "$file")
  else
    input=$(cat)
  fi

  run_program check "$today" "$input"
}

case "${1:-}" in
  check) shift; cmd_check "$@" ;;
  *) usage ;;
esac
