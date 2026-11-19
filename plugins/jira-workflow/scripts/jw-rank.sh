#!/bin/bash
# Rank the descendants of a container. Read one JSON object from FILE or stdin.
set -euo pipefail
dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() {
  echo "usage: jw-rank.sh check [--today YYYY-MM-DD] [--dor FILE] [FILE]" >&2
  exit 2
}

[[ ${1:-} == check ]] || usage
shift
today=$(date +%Y-%m-%d)
dor_args=(--argjson dor_pages '[{}]')
file=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --today) [[ $# -ge 2 ]] || usage; today="$2"; shift 2 ;;
    --dor) [[ $# -ge 2 && -f "$2" && -r "$2" ]] || usage
           dor_args=(--slurpfile dor_pages "$2"); shift 2 ;;
    -) [[ -z "$file" ]] || usage; file=-; shift ;;
    -*) usage ;;
    *) [[ -z "$file" && -f "$1" && -r "$1" ]] || usage; file="$1"; shift ;;
  esac
done

hierarchy=$(bash "$dir/jw-config.sh" hierarchy)
# Compare calendar dates in UTC across daylight saving changes.
TZ=UTC jq -escS --arg today "$today" --argjson cfg "$hierarchy" "${dor_args[@]}" \
  -f "$dir/jw-rank.jq" "${file:--}" || exit 2
