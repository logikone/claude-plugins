#!/usr/bin/env bash
# Unit tests for scripts/jw-sections.sh. The script reads a plain description on stdin and
# prints its sections as JSON, through the parser of jw-sections.jq. The mod runs it for
# chain_context. The parser has its own tests through jw-align and jw-review; these cover
# the wrapper: the stdin contract, the empty input, the exit code, and the key order.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=align-lib.sh
. "$SCRIPT_DIR/align-lib.sh"

SECTIONS="$PLUGIN_DIR/jw-sections.sh"

# sections TEXT: run the script with TEXT on stdin. Sets RC, and prints stdout.
sections() {
  local out
  out=$(printf '%s' "$1" | bash "$SECTIONS" 2> /dev/null)
  RC=$?
  printf '%s' "$out"
}

out=$(sections $'## Purpose\n\nShip it.\n\n## KPIs\n\n- one\n- two\n')
assert_eq '{"kpis":"- one\n- two","purpose":"Ship it."}' "$out" "headings give one key each, with the keys sorted"
assert_eq "0" "$RC" "a description with sections exits 0"

out=$(sections $'Purpose:\nShip it.\n\n**KPIs**\nthree\n')
assert_eq '{"kpis":"three","purpose":"Ship it."}' "$out" "a label on its own line, with a colon or in bold, starts a section"

out=$(sections $'## Objective\nAim here.\n')
assert_eq '{"purpose":"Aim here."}' "$out" "an accepted alias fills its section key"

out=$(sections $'## Purpose\nA\n## Notes\nignored\n## KPIs\nB\n')
assert_eq '{"kpis":"B","purpose":"A"}' "$out" "an unknown heading ends a section and adds none"

out=$(sections $'Just some text with no label.\n')
assert_eq '{}' "$out" "a description with no label prints an empty object"

out=$(sections '')
assert_eq '{}' "$out" "empty input prints an empty object"
assert_eq "0" "$RC" "empty input exits 0"

out=$(sections $'  \n\n')
assert_eq '{}' "$out" "input of blank lines prints an empty object"

out=$(printf 'x' | bash "$SECTIONS" extra 2> /dev/null); RC=$?
assert_eq "2" "$RC" "an argument exits 2"

align_finish
