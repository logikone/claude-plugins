#!/bin/bash
# jw-epic-audit.sh <parent-key> <children-file>
#
# Read one JSON array of {key,status,summary} from the live child query.
# Check each Done child with jw-gh-evidence.sh. JW_GH_EVIDENCE overrides its path.
# Emit one compact JSON report with parent, children, and counts. Each child
# has a key, status, and verdict. An ok child also has pr {number,title,url}.
#
# Exit codes:
#   0  Every child is ok, or the array is empty.
#   1  A child is no-merged-pr or not-done. No child is evidence-unavailable.
#   2  A child is evidence-unavailable, or the input is invalid.
set -uo pipefail

if [[ $# != 2 || -z ${1:-} || ! -f ${2:-} || ! -r ${2:-} ]]; then
  echo "usage: jw-epic-audit.sh <parent-key> <children-file>" >&2
  exit 2
fi

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
evidence=${JW_GH_EVIDENCE:-"$script_dir/jw-gh-evidence.sh"}

# Validate the whole file before the first lookup. Keep one child per line.
children=$(jq -cs '
  def child: type == "object" and (.key | type == "string" and length > 0)
    and (.status | type == "string") and (.summary | type == "string");
  if length == 1 and (.[0] | type == "array" and all(.[]; child))
  then .[0][] | {key,status}
  else error("expected one array of children with key, status, and summary") end
' < "$2") || exit 2

audit_children() {
  local child key pr rc verdict
  while IFS= read -r child; do
    [[ -n $child ]] || continue
    key=$(jq -r 'select(.status == "Done") | .key' <<< "$child") || return 2
    verdict=not-done
    pr=null
    if [[ -n $key ]]; then
      rc=0
      pr=$(JW_GH_KEY_ONLY=1 "$evidence" "$key" </dev/null) || rc=$?
      case "$rc" in
        0)
          if pr=$(jq -cse '
            select(length == 1) | .[0] |
            select((.number | type == "number") and (.title | type == "string")
              and (.url | type == "string")) | {number,title,url}
          ' <<< "$pr"); then
            verdict=ok
          else
            verdict=evidence-unavailable
          fi ;;
        1) verdict=no-merged-pr ;;
        *) verdict=evidence-unavailable ;;
      esac
    fi
    [[ $verdict == ok ]] || pr=null
    jq -c --arg verdict "$verdict" --argjson pr "$pr" '
      . + {verdict: $verdict} + (if $pr == null then {} else {pr: $pr} end)
    ' <<< "$child" || return 2
  done <<< "$children"
}

report=$(audit_children | jq -cs --arg parent "$1" '
  {parent: $parent, children: ., counts: (reduce .[] as $child
    ({ok:0, no_merged_pr:0, evidence_unavailable:0, not_done:0};
     .[$child.verdict | gsub("-"; "_")] += 1))}
') || exit 2
printf '%s\n' "$report"
if jq -e '.counts.evidence_unavailable > 0' >/dev/null <<< "$report"; then exit 2; fi
if jq -e '.counts.no_merged_pr + .counts.not_done > 0' >/dev/null <<< "$report"; then exit 1; fi
exit 0
