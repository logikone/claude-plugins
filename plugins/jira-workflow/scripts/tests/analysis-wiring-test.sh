#!/usr/bin/env bash
# Pin the dispatch boundary and both local paths.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$SCRIPT_DIR/align-lib.sh"
plugin="$(cd "$SCRIPT_DIR/../.." && pwd)"
router="$plugin/references/analysis-routing.md"
for term in 'codex:codex-rescue' 'Agent('; do
  assert_eq "" "$(grep -F -- "$term" "$router")" "the router omits $term"
done
assert_eq "" "$(grep -rilE 'jw-analysis|analysis-routing|codex-companion' "$plugin/hooks")" "no hook enters the router or calls the Codex companion"
assert_eq $'jira-groom\njira-hierarchy-review' \
  "$(grep -lF 'references/analysis-routing.md' "$plugin"/skills/*/SKILL.md | awk -F/ '{print $(NF-1)}' | sort)" \
  "only the pilot skills use the router"

check_step() {
  local skill="$1" step="$2" op="$3" section
  section=$(awk -v step="$step" '/^### Step / { show = ($3 == step) } show' "$plugin/skills/$skill/SKILL.md")
  assert_eq yes "$(grep -qF "$op" <<< "$section" && grep -qF 'fallback' <<< "$section" && echo yes)" "$skill routes $op in Step $step and keeps its fallback"
}
check_step jira-groom 2 groom-backlog
check_step jira-hierarchy-review 5 review-hierarchy

for term in 'codex-companion.mjs' 'node "$companion" task --fresh < "$prompt" > "$result" 2> "$progress"' '90000' 'uncovered_act' 'original local analysis once'; do
  assert_eq yes "$(grep -qF -- "$term" "$router" && echo yes)" "the router requires $term"
done
for line in 'analysis route: codex (ready)' \
            'analysis route: local (empty batch)' \
            'analysis route: local (evidence cannot travel intact)' \
            'analysis route: local (evidence exceeds 32768 bytes)' \
            'analysis route: local (project opted out)' \
            'analysis route: local (unknown project)' \
            'analysis route: local (config unavailable)' \
            'analysis route: local (retention forbidden)' \
            'analysis route: local (helper unavailable)' \
            'analysis route: local (codex reply rejected: <reason>)'; do
  assert_eq yes "$(grep -qF -- "$line" "$router" && echo yes)" "the router specifies $line"
done
assert_eq yes "$(grep -qF 'print its `line` verbatim' "$router" && echo yes)" "the main thread prints the helper decision"
align_finish
