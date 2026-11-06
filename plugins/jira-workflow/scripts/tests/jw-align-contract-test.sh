#!/usr/bin/env bash
# Contract test: the shipped documents and jw-align.jq agree. The alias table in
# references/hierarchy.md and the container templates in references/issue-templates.md
# are the text a team reads, and the program reads descriptions written from them. Each
# case drives the real script through its behavior, so a change to either side
# that breaks the other fails here.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=align-lib.sh
. "$SCRIPT_DIR/align-lib.sh"
REFS="$(cd "$PLUGIN_DIR/.." && pwd)/references"

TODAY=2026-11-04
new_root
trap 'rm -rf "$WORK"' EXIT

# card_for TYPE LEVEL DESCRIPTION: check a Story under one ancestor of this type
# and print the ancestor's card.
card_for() {
  local anc
  anc=$(issue PROJ-4 "$1" "$2" indeterminate null "$(jq -nc --arg d "$3" '{description: $d}')")
  align check --today "$TODAY" <<<"$(pile "$(arr "$(issue PROJ-10 Story 0 new PROJ-4)")" "$(arr "$anc")")"
  printf '%s' "$OUT" | jq -c '.cards["PROJ-4"]'
}

# Every alias row of the table maps to its key.
rows=$(awk -F'|' '/^\| `[a-z_]+`/ {
  key = $2; gsub(/[ `]/, "", key)
  n = split($3, a, ",")
  for (i = 1; i <= n; i++) { al = a[i]; sub(/^ +/, "", al); sub(/ +$/, "", al); print key "\t" al }
}' "$REFS/hierarchy.md")
assert_eq "yes" "$([ "$(printf '%s\n' "$rows" | wc -l | tr -d ' ')" -ge 20 ] && echo yes || echo "$rows")" \
  "the alias table in hierarchy.md holds every alias row"
while IFS=$'\t' read -r key alias; do
  [ -n "$key" ] || continue
  got=$(card_for Epic 1 "$(printf '## %s\nText for %s' "$alias" "$alias")" | jq -r --arg k "$key" '.sections[$k] // "<none>"')
  assert_eq "Text for $alias" "$got" "the heading '$alias' maps to $key"
done <<<"$rows"

# The other direction: every heading that the program accepts is a row of the
# document, so a heading cannot work without being written down.
doc_aliases=$(printf '%s\n' "$rows" | awk -F'\t' '{ print tolower($2) }' | sort)
prog_aliases=$(jq -n -r -L "$PLUGIN_DIR" 'include "jw-sections"; ALIAS | keys[]' 2>/dev/null | sort)
assert_eq "$doc_aliases" "$prog_aliases" "every heading in jw-sections.jq is a row of the table in hierarchy.md"

# Each shipped container template fills its own required sections.
# template_block HEADING: the first fenced block under that heading.
template_block() {
  awk -v h="## $1" '
    $0 == h { want = 1; next }
    want && /^```/ { if (infence) exit; infence = 1; next }
    want && infence { print }
  ' "$REFS/issue-templates.md"
}
check_template() {
  local heading="$1" type="$2" level="$3" block
  block=$(template_block "$heading")
  assert_eq "yes" "$([ -n "$block" ] && echo yes || echo "no block under $heading")" "the $heading has a fenced block"
  assert_eq "[]" "$(card_for "$type" "$level" "$block" | jq -c .missing)" \
    "the $heading fills the required sections of a $type"
}
check_template "Strategic Initiative Format" "Strategic Initiative" 4
check_template "Program Format" Program 3
check_template "Project Format" Project 2
check_template "Epic Format" Epic 1

align_finish
