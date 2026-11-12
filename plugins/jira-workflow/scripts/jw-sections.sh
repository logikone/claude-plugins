#!/bin/bash
# jw-sections.sh — print the sections of a plain description as JSON. No Jira call.
#
#   jw-sections.sh < description.txt
#
# It reads a plain description on stdin and prints one compact JSON object with sorted keys.
# Each key is a section that the description holds: purpose, kpis, in_scope, out_of_scope,
# decisions, ends_when, or admission_test. The value is the text of that section. The parser
# is `sections` in jw-sections.jq, the one that jw-align.sh and jw-review.sh share, so the
# accepted headings match references/hierarchy.md. Empty input, or text with no label, prints {}.
#
# The mod runs this script for chain_context. It never reads settings. The mod passes plain
# text, so an ADF description goes through the mod first.
#
# Exit codes: 0 ok, 2 usage error (any argument).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [ $# -ne 0 ]; then
  echo "usage: jw-sections.sh < description" >&2
  exit 2
fi

jq -S -c -R -s -L "$SCRIPT_DIR" 'include "jw-sections"; sections'
