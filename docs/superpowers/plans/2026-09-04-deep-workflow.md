# deep-workflow Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a `deep:deep-workflow` skill that classifies a subject, plans a set of research artifacts, runs them through the existing research skills with a gate on either side of each, and ends by offering to generate one plugin component grounded in all of them.

**Architecture:** A new `scripts/deep-workflow.sh` owns run state in a JSON manifest at `<output_dir>/.deep-workflow/<slug>.json`. The skill drives the stage flow, invoking `deep-profession`, `deep-research`, and `deep-generate` through the `Skill` tool rather than inlining them, and re-reading the manifest after every sub-skill because `Skill` returns no value. `deep-artifact.sh` gains one subcommand, `component-path`, so generated-component destinations (plugin / project `.claude/` / user `~/.claude/` / named path) resolve in one place.

**Tech Stack:** Bash 3.2 (macOS system bash), `jq`, `python3` (validate.sh only). No new dependencies.

**Spec:** `docs/superpowers/specs/2026-09-03-deep-workflow-design.md`

**ADR:** `docs/adr/0003-deep-workflow-invokes-sub-skills.md` — why sub-skills are invoked, not inlined.

## Global Constraints

- **Portability: macOS/BSD userland.** No GNU-only flags. Specifically: no `realpath --relative-to`, no `sed -i` without a backup suffix, no `date -d`. Strip the repo-root prefix with bash parameter expansion (`${abs#"$DEEP_ROOT"/}`).
- **Bash 3.2.** No associative arrays, no `${var^^}`, no `mapfile`.
- **`shellcheck` must pass clean** on every new and modified script. Run it yourself — **CI does not gate on it** (`grep -rn shellcheck ci/ .github/` finds only `# shellcheck source=` directives), so a warning nobody sees is a warning that ships. Every existing script in this plugin is clean; keep it that way.
- **Every write is atomic**: `mktemp` in the target directory, write, `mv`. Copy `_atomic_write` from `deep-artifact.sh` — never leave a half-written manifest.
- **Scripts anchor to the project root, not `pwd`.** Source `deep-config.sh` and use its `DEEP_ROOT` and `deep_output_dir`. Both print **absolute** paths.
- **Exit-code contract for `deep-workflow.sh`:** `0` success · `1` manifest not found, or `next` found no pending artifact · `2` bad arguments, invalid JSON, unknown subcommand · `3` `init` against an `in_progress` manifest.
- **Manifest `artifacts[].path` is repo-relative on disk, absolute at the boundary.** `mark` normalizes on the way in; `done` and `paths` absolutize on the way out. No consumer ever concatenates a root itself.
- **Skill frontmatter must contain `name:`, `description:`, and `version:`** — `plugins/deep/tests/validate.sh` fails the build without all three.
- **Timestamps:** `date -u +%Y-%m-%dT%H:%M:%SZ` for manifest fields. (`deep-artifact.sh` uses date-only `%Y-%m-%d` for artifacts; do not change it.)
- **Version bumps are CI-enforced** by `ci/check-version-bumps.sh`: on a pull request or on `main`, `.github/workflows/ci.yml:31` sets `STRICT_MODE=true`, which turns a missing bump from a warning into a failure. It diffs against the **merge base**, so one bump in the final commit covers the whole branch. `plugins/deep/.claude-plugin/plugin.json` and the `deep` entry in `.claude-plugin/marketplace.json` both go to `0.3.0`.

---

## File Structure

| Path | Responsibility |
|---|---|
| `plugins/deep/scripts/deep-workflow.sh` | **New.** Run-manifest lifecycle only: `path`, `init`/archive, `read`, `add`, `mark`, `next`, `done`, `paths`, `complete`, `list`. Knows nothing about research content. |
| `plugins/deep/scripts/tests/deep-workflow-test.sh` | **New.** Unit tests for the above. Auto-discovered by CI's `*/scripts/tests/*-test.sh` glob. |
| `plugins/deep/scripts/deep-artifact.sh` | **Modified.** One new subcommand, `component-path` — the only place a generated component's destination path is derived. |
| `plugins/deep/scripts/tests/deep-artifact-test.sh` | **Modified.** `component-path` cases. |
| `plugins/deep/skills/deep-workflow/SKILL.md` | **New.** The stage flow and its gates. The only file that invokes other skills. |
| `plugins/deep/skills/deep-profession/SKILL.md` | **Modified.** `--in-workflow`, `--refresh`. |
| `plugins/deep/skills/deep-research/SKILL.md` | **Modified.** `--in-workflow`, `--refresh`. |
| `plugins/deep/skills/deep-generate/SKILL.md` | **Modified.** `--from-manifest`; Step 3 becomes the destination prompt for every caller. |
| `plugins/deep/tests/validate.sh` | **Modified.** Expect the new skill and script. |
| `plugins/deep/references/helper-scripts.md` | **Modified.** Contract for `deep-workflow.sh` and `component-path`. |
| `plugins/deep/README.md` | **Modified.** Skills table, quick start, helper scripts, output layout, gitignore note. |
| `plugins/deep/.claude-plugin/plugin.json`, `.claude-plugin/marketplace.json`, `CLAUDE.md` | **Modified.** Version bump and repo-level docs. |

Task order matters: the script (1–3) before the subcommand that skills call (4), before the skills that call them (5–7), with docs and wiring last (8). Tasks 1–4 are testable in isolation; 5–8 are verified by `validate.sh` plus explicit greps.

---

## Task 1: `deep-workflow.sh` — paths, init, archive, read

**Files:**
- Create: `plugins/deep/scripts/deep-workflow.sh`
- Test: `plugins/deep/scripts/tests/deep-workflow-test.sh`

**Interfaces:**
- Consumes: `deep-config.sh`'s `DEEP_ROOT` and `deep_output_dir()` (both absolute), by sourcing.
- Produces: `path <slug>`, `init <slug> <manifest-json>`, `read <slug>`. Later tasks add subcommands to the same `case` dispatch and reuse the private helpers `_wf_dir`, `_wf_path`, `_wf_read`, `_atomic_write`, `_now`, `_require_object`, `_normalize_artifact` (one artifact, validated, defaults applied), and `_normalize_manifest` (the same for every entry in `artifacts[]`).

- [ ] **Step 1: Write the failing test file**

Create `plugins/deep/scripts/tests/deep-workflow-test.sh`. This mirrors `deep-artifact-test.sh`'s harness exactly — same `check`, same `new_root`, same `RC=$?` idiom.

```bash
#!/usr/bin/env bash
# Unit tests for deep-workflow.sh — run manifests for deep:deep-workflow.
set -uo pipefail

DEEP_WORKFLOW="$(cd "$(dirname "$0")/.." && pwd)/deep-workflow.sh"
PASS=0
FAIL=0
WORK=""

check() {
  local name="$1" expected="$2" actual="$3"
  if [[ "$expected" == "$actual" ]]; then
    echo "  OK  $name"
    ((PASS++)) || true
  else
    echo "FAIL  $name — expected '$expected', got '$actual'"
    ((FAIL++)) || true
  fi
}

# Each test group gets a fresh project root with output_dir=out.
new_root() {
  WORK=$(mktemp -d)
  printf '%s' '{"output_dir":"out"}' > "$WORK/deep.json"
}

wf() {
  CLAUDE_PROJECT_DIR="$WORK" bash "$DEEP_WORKFLOW" "$@" 2>/dev/null
  return $?
}

# A minimal in_progress manifest with one pending artifact.
manifest_json() {
  local slug="${1:-software-architect}" status="${2:-in_progress}"
  cat <<EOF
{
  "run_id": "$slug",
  "subject": "Software Architect",
  "kind": "profession",
  "goal": {"type": "agent", "destination": {"kind": "project", "name": null}},
  "depth": "standard",
  "live": false,
  "status": "$status",
  "created_at": "2026-09-03T12:00:00Z",
  "updated_at": "2026-09-03T12:00:00Z",
  "artifacts": [
    {"id": "a1", "kind": "profession", "subject": "Software Architect",
     "slug": "$slug", "status": "pending", "path": null, "note": "primary"}
  ]
}
EOF
}

RC=0
new_root

# --- path -------------------------------------------------------------------

OUT=$(wf path software-architect); RC=$?
check "path is the manifest inside .deep-workflow" \
  "$WORK/out/.deep-workflow/software-architect.json" "$OUT"

OUT=$(wf path); RC=$?
check "path with no slug is a usage error" "2" "$RC"

# --- init -------------------------------------------------------------------

OUT=$(wf read software-architect); RC=$?
check "read on a missing manifest exits 1" "1" "$RC"

OUT=$(wf init software-architect "$(manifest_json)"); RC=$?
check "init succeeds on a fresh slug" "0" "$RC"
check "init created the manifest directory" "present" \
  "$([[ -d "$WORK/out/.deep-workflow" ]] && echo present || echo absent)"

OUT=$(wf read software-architect | jq -r '.subject'); RC=$?
check "read round-trips what init wrote" "Software Architect" "$OUT"

OUT=$(find "$WORK/out/.deep-workflow" -name '*.json.*' | wc -l | tr -d ' ')
check "no mktemp debris is left behind" "0" "$OUT"

OUT=$(wf init software-architect '{"not":'); RC=$?
check "init rejects invalid JSON" "2" "$RC"

OUT=$(wf init software-architect '["an","array"]'); RC=$?
check "init rejects a non-object manifest" "2" "$RC"

# --- init against an existing run -------------------------------------------

# The retry carries a different subject, so this check can actually fail if
# init ever overwrites an in-progress run.
OUT=$(wf init software-architect "$(manifest_json | jq '.subject = "Overwritten"')"); RC=$?
check "init on an in_progress manifest exits 3" "3" "$RC"

OUT=$(wf read software-architect | jq -r '.subject'); RC=$?
check "the refused init left the original manifest intact" "Software Architect" "$OUT"

# Complete the run by hand, then re-init: the predecessor gets archived.
COMPLETED=$(wf read software-architect | jq '.status = "complete"')
printf '%s\n' "$COMPLETED" > "$WORK/out/.deep-workflow/software-architect.json"

OUT=$(wf init software-architect "$(manifest_json software-architect)"); RC=$?
check "init over a complete manifest succeeds" "0" "$RC"
check "the predecessor was archived under its created_at stamp" "present" \
  "$([[ -f "$WORK/out/.deep-workflow/software-architect.20260903T120000Z.json" ]] \
     && echo present || echo absent)"

OUT=$(jq -r '.status' "$WORK/out/.deep-workflow/software-architect.20260903T120000Z.json")
check "the archive keeps its own status" "complete" "$OUT"

OUT=$(wf read software-architect | jq -r '.status'); RC=$?
check "the current manifest is the new run" "in_progress" "$OUT"

# A second archive with the same created_at must not clobber the first.
COMPLETED=$(wf read software-architect | jq '.status = "complete"')
printf '%s\n' "$COMPLETED" > "$WORK/out/.deep-workflow/software-architect.json"
OUT=$(wf init software-architect "$(manifest_json software-architect)"); RC=$?
check "init refuses to clobber an existing archive" "2" "$RC"

# --- init validates the plan it is given ------------------------------------

# A manifest is hand-editable, so the shape is checked rather than assumed.
new_root
BAD=$(manifest_json | jq '.artifacts[0].kind = "profile"')
OUT=$(wf init software-architect "$BAD"); RC=$?
check "init rejects an artifact with an unknown kind" "2" "$RC"
check "init wrote nothing on a rejected plan" "1" \
  "$([ -f "$WORK/out/.deep-workflow/software-architect.json" ] && echo 0 || echo 1)"

BAD=$(manifest_json | jq '.artifacts[0].slug = ""')
OUT=$(wf init software-architect "$BAD"); RC=$?
check "init rejects an artifact with no slug" "2" "$RC"

BAD=$(manifest_json | jq '.artifacts[0].status = "researching"')
OUT=$(wf init software-architect "$BAD"); RC=$?
check "init rejects an artifact with an unknown status" "2" "$RC"

# No id and an empty subject: the entry that a message built with `//` would
# label as "" and let through.
BAD=$(manifest_json | jq '.artifacts[0] |= (del(.id) | .subject = "")')
OUT=$(wf init software-architect "$BAD"); RC=$?
check "init rejects an unnameable artifact" "2" "$RC"

# status and path each have one sensible starting value, so a caller may omit them.
THIN=$(manifest_json | jq '.artifacts[0] |= del(.status, .path)')
OUT=$(wf init software-architect "$THIN"); RC=$?
check "init accepts an artifact without status or path" "0" "$RC"
OUT=$(wf read software-architect | jq -r '.artifacts[0].status')
check "init defaults a missing status to pending" "pending" "$OUT"
OUT=$(wf read software-architect | jq -r '.artifacts[0] | has("path")')
check "init fills in a missing path as null" "true" "$OUT"

# --- dispatch ---------------------------------------------------------------

OUT=$(wf); RC=$?
check "no subcommand is a usage error" "2" "$RC"

OUT=$(wf bogus software-architect); RC=$?
check "an unknown subcommand is a usage error" "2" "$RC"

# A corrupt manifest is a hard error, not an in-progress run: treating it as
# in_progress would make init exit 3 forever with no way to start over.
printf 'not json' > "$WORK/out/.deep-workflow/corrupt.json"
OUT=$(wf init corrupt "$(manifest_json corrupt)"); RC=$?
check "init on a corrupt manifest is an error, not exit 3" "2" "$RC"
OUT=$(wf read corrupt); RC=$?
check "read on a corrupt manifest exits 1" "1" "$RC"

rm -rf "$WORK"

echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
```

- [ ] **Step 2: Run the test to verify it fails**

```bash
chmod +x plugins/deep/scripts/tests/deep-workflow-test.sh
bash plugins/deep/scripts/tests/deep-workflow-test.sh
```

Expected: every case fails. The first line of output will be a `FAIL` for the `path` case, because `deep-workflow.sh` does not exist yet (`wf` swallows stderr, so you see empty output rather than a "No such file" message).

- [ ] **Step 3: Write the script**

Create `plugins/deep/scripts/deep-workflow.sh`:

```bash
#!/bin/bash
# deep-workflow.sh — run manifests for the deep:deep-workflow orchestrator.
#
# A manifest records one research run: its subject, its classification, the
# component it is meant to produce, and every research artifact planned for it.
# It lives at <output_dir>/.deep-workflow/<slug>.json and is the authority on
# the run — deep-workflow invokes its sub-skills through the Skill tool, which
# returns no value, so the run is re-read from disk rather than remembered.
#
# Run state is deliberately NOT part of deep-artifact.sh: that script is about
# artifacts, and every skill in the plugin sources it.
#
# Exit codes:
#   0  success
#   1  manifest not found, or `next` found no pending artifact
#   2  bad arguments, invalid JSON input, or unknown subcommand
#   3  `init` against a manifest whose run is still in_progress
#
# jq filters are single-quoted on purpose: $id, $st and friends are jq
# variables bound with --arg, not shell expansions.
# shellcheck disable=SC2016

# shellcheck source=./deep-config.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/deep-config.sh"

set -euo pipefail

_now() { date -u +%Y-%m-%dT%H:%M:%SZ; }

_wf_dir() { printf '%s\n' "$(deep_output_dir)/.deep-workflow"; }

_wf_path() { printf '%s\n' "$(_wf_dir)/$1.json"; }

# Atomic write: never leave a half-written manifest behind on interrupt.
_atomic_write() {
  local target="$1" content="$2" tmp
  mkdir -p "$(dirname "$target")"
  tmp=$(mktemp "${target}.XXXXXX")
  printf '%s\n' "$content" > "$tmp"
  mv "$tmp" "$target"
}

# Print the manifest, or exit 1. A corrupt manifest is a miss: there is
# nothing safe to resume from either way.
_wf_read() {
  local file
  file=$(_wf_path "$1")
  [ -f "$file" ] || exit 1
  jq -e '.' "$file" 2>/dev/null || exit 1
}

_require_object() {
  if ! printf '%s' "$1" | jq -e 'type == "object"' >/dev/null 2>&1; then
    echo "deep-workflow: expected a JSON object" >&2
    exit 2
  fi
}

# What an artifact is, as a jq predicate. The skill is the usual writer and
# always sends the full shape, but a manifest is hand-editable by design —
# `init` refuses to clobber a run in flight precisely so a human can go and
# look — so the shape is checked rather than assumed. An artifact with no slug
# reaches the pre-gate as `deep-artifact.sh path report null`, which asks the
# user to research nothing.
_ARTIFACT_PREDICATE='
def bad_artifact:
  ((.kind // "") != "profession" and (.kind // "") != "report")
  or (((.subject // "") | tostring) == "")
  or (((.slug // "") | tostring) == "")
  or ((.status // "pending") as $s
      | $s != "pending" and $s != "done" and $s != "skipped");
'

# Fill in the two fields with exactly one sensible starting value, so a caller
# never has to send them.
_ARTIFACT_DEFAULTS='.status = (.status // "pending") | .path = (.path // null)'

# Validate one artifact and print it with defaults applied.
_normalize_artifact() {
  local json="$1"
  _require_object "$json"
  if printf '%s' "$json" | jq -e "$_ARTIFACT_PREDICATE bad_artifact" >/dev/null; then
    echo "deep-workflow: invalid artifact — needs kind (profession|report), subject, slug; status must be pending, done, or skipped" >&2
    exit 2
  fi
  printf '%s' "$json" | jq -c "$_ARTIFACT_DEFAULTS"
}

# Validate every artifact in a manifest and print it with defaults applied.
_normalize_manifest() {
  local json="$1" count bad
  # Count first, then name. An artifact with no `id` and an empty `subject`
  # labels as "" — jq's `//` passes an empty string through — so a check on the
  # joined string would let exactly the worst entry go by.
  count=$(printf '%s' "$json" | jq "$_ARTIFACT_PREDICATE"'
    [.artifacts[]? | select(bad_artifact)] | length')
  if [ "$count" -gt 0 ]; then
    bad=$(printf '%s' "$json" | jq -r "$_ARTIFACT_PREDICATE"'
      [.artifacts[]? | select(bad_artifact)
       | if ((.id // "") | tostring) != "" then .id
         elif ((.subject // "") | tostring) != "" then .subject
         else "(unnamed)" end] | join(", ")')
    echo "deep-workflow: $count invalid artifact(s) in manifest: $bad — each needs kind (profession|report), subject, slug" >&2
    exit 2
  fi
  printf '%s' "$json" | jq -c '.artifacts = [.artifacts[]? | '"$_ARTIFACT_DEFAULTS"']'
}

# init refuses only when a run is still in flight — that is the one case where
# overwriting loses work. A completed predecessor is archived under its own
# created_at so the slug stays the stable name for the current run.
_init() {
  local slug="$1" json="$2" file normalized
  _require_object "$json"
  # Validate before touching disk: a rejected plan must not archive a
  # predecessor. `|| exit 2` because _normalize_manifest's own exit fires in
  # the command substitution's subshell — without it a rejected plan would
  # write an empty manifest.
  normalized=$(_normalize_manifest "$json") || exit 2
  file=$(_wf_path "$slug")

  if [ -f "$file" ]; then
    local status stamp archive
    # A corrupt manifest must not read as in_progress: `read` exits 1 on it,
    # so the skill would offer a fresh run, land back here, and exit 3 forever.
    if ! jq -e '.' "$file" >/dev/null 2>&1; then
      echo "deep-workflow: manifest at '$file' is not valid JSON — move it aside" >&2
      exit 2
    fi
    status=$(jq -r '.status // "in_progress"' "$file")
    if [ "$status" != "complete" ]; then
      echo "deep-workflow: run '$slug' is still in progress — resume it or complete it" >&2
      exit 3
    fi
    stamp=$(jq -r '.created_at // ""' "$file" | tr -cd '[:alnum:]')
    if [ -z "$stamp" ]; then stamp=$(_now | tr -cd '[:alnum:]'); fi
    archive="$(_wf_dir)/$slug.$stamp.json"
    if [ -e "$archive" ]; then
      echo "deep-workflow: archive '$archive' already exists — move it aside" >&2
      exit 2
    fi
    mv "$file" "$archive"
  fi

  _atomic_write "$file" "$(printf '%s' "$normalized" | jq '.')"
}

_usage() {
  cat >&2 <<'EOF'
usage: deep-workflow.sh <command> [args]
  path <slug>                     print the manifest path
  init <slug> <manifest-json>     write a new run; exit 3 if one is in progress
  read <slug>                     print the manifest; exit 1 if absent
EOF
  exit 2
}

case "${1:-}" in
  path)  [ $# -eq 2 ] || _usage; _wf_path "$2" ;;
  init)  [ $# -eq 3 ] || _usage; _init "$2" "$3" ;;
  read)  [ $# -eq 2 ] || _usage; _wf_read "$2" ;;
  *)     _usage ;;
esac
```

- [ ] **Step 4: Run the test to verify it passes**

```bash
chmod +x plugins/deep/scripts/deep-workflow.sh
bash plugins/deep/scripts/tests/deep-workflow-test.sh
```

Expected: `Results: 28 passed, 0 failed`.

- [ ] **Step 5: Run shellcheck**

```bash
shellcheck plugins/deep/scripts/deep-workflow.sh plugins/deep/scripts/tests/deep-workflow-test.sh
```

Expected: no output. If `SC2016` fires on a jq filter, confirm the file-wide `# shellcheck disable=SC2016` directive sits above the first command (it must precede the `.` source line to apply file-wide).

- [ ] **Step 6: Commit**

```bash
git add plugins/deep/scripts/deep-workflow.sh plugins/deep/scripts/tests/deep-workflow-test.sh
git commit -m "feat(deep): add deep-workflow.sh with path, init, and read

init archives a completed predecessor under its created_at stamp and exits
3 only when a run is still in progress, so <slug>.json is always the
current run and no in-flight run is ever silently overwritten."
```

---

## Task 2: `add` and `mark`

**Files:**
- Modify: `plugins/deep/scripts/deep-workflow.sh`
- Test: `plugins/deep/scripts/tests/deep-workflow-test.sh`

**Interfaces:**
- Consumes: `_wf_read`, `_wf_path`, `_atomic_write`, `_now`, `_require_object` from Task 1.
- Produces: `add <slug> <artifact-json>` prints the assigned id (`a2`, `a3`, …) on stdout. `mark <slug> <id> <status> [path] [note]` writes silently. Task 3's `next` and `paths` read what these two write; Task 7's skill calls `add` for follow-up topics and `mark` after every sub-skill.

- [ ] **Step 1: Write the failing tests**

Append to `plugins/deep/scripts/tests/deep-workflow-test.sh`, immediately **before** the `# --- dispatch ---` section (the dispatch and cleanup blocks must stay last):

```bash
# --- add --------------------------------------------------------------------

new_root
wf init software-architect "$(manifest_json)" >/dev/null

OUT=$(wf add software-architect \
  '{"kind":"report","subject":"event-driven architecture tradeoffs","slug":"event-driven-architecture-tradeoffs","status":"pending","path":null,"note":"supporting"}'); RC=$?
check "add prints the id it assigned" "a2" "$OUT"

OUT=$(wf read software-architect | jq -r '.artifacts | length')
check "add appends rather than replaces" "2" "$OUT"

OUT=$(wf read software-architect | jq -r '.artifacts[0].id')
check "add left the first artifact alone" "a1" "$OUT"

OUT=$(wf add software-architect \
  '{"kind":"report","subject":"platform team topologies","slug":"platform-team-topologies","status":"pending","path":null,"note":"supporting"}'); RC=$?
check "add assigns sequential ids" "a3" "$OUT"

OUT=$(wf read software-architect | jq -r '.updated_at')
check "add bumped updated_at" "changed" \
  "$([[ "$OUT" != "2026-09-03T12:00:00Z" ]] && echo changed || echo unchanged)"

OUT=$(wf add software-architect '{"not":'); RC=$?
check "add rejects invalid JSON" "2" "$RC"

# A missing manifest is reported before the artifact's shape is judged.
OUT=$(wf add missing-run '{"kind":"report"}'); RC=$?
check "add on a missing manifest exits 1" "1" "$RC"

OUT=$(wf add software-architect '{"kind":"profile","subject":"x","slug":"x"}'); RC=$?
check "add rejects an unknown kind" "2" "$RC"

OUT=$(wf add software-architect '{"kind":"report","slug":"x"}'); RC=$?
check "add rejects an artifact with no subject" "2" "$RC"

OUT=$(wf add software-architect '{"kind":"report","subject":"x"}'); RC=$?
check "add rejects an artifact with no slug" "2" "$RC"

OUT=$(wf read software-architect | jq -r '.artifacts | length')
check "a rejected artifact was not appended" "3" "$OUT"

OUT=$(wf add software-architect '{"kind":"report","subject":"thin","slug":"thin"}'); RC=$?
check "add accepts an artifact without status or path" "a4" "$OUT"
OUT=$(wf read software-architect | jq -r '.artifacts[3].status')
check "add defaults a missing status to pending" "pending" "$OUT"
OUT=$(wf read software-architect | jq -r '.artifacts[3].path')
check "add fills in a missing path as null" "null" "$OUT"

OUT=$(wf add software-architect); RC=$?
check "add with too few arguments is a usage error" "2" "$RC"

# --- mark -------------------------------------------------------------------

OUT=$(wf mark software-architect a1 done "$WORK/out/software-architect.json"); RC=$?
check "mark succeeds" "0" "$RC"

OUT=$(wf read software-architect | jq -r '.artifacts[0].status')
check "mark set the status" "done" "$OUT"

OUT=$(wf read software-architect | jq -r '.artifacts[0].path')
check "mark normalized an absolute path to repo-relative" \
  "out/software-architect.json" "$OUT"

OUT=$(wf mark software-architect a2 done "out/research/event-driven.json"); RC=$?
check "mark accepts an already-relative path" "0" "$RC"
OUT=$(wf read software-architect | jq -r '.artifacts[1].path')
check "mark left the relative path unchanged" "out/research/event-driven.json" "$OUT"

# Regenerating overwrites the path of an artifact that is already done.
OUT=$(wf mark software-architect a1 done "out/software-architect.json"); RC=$?
check "mark overwrites the path of a done artifact" "0" "$RC"

OUT=$(wf mark software-architect a3 skipped "" "no sources found"); RC=$?
check "mark records a note with a skip" "0" "$RC"
OUT=$(wf read software-architect | jq -r '.artifacts[2].note')
check "the skip reason is on the artifact" "no sources found" "$OUT"
OUT=$(wf read software-architect | jq -r '.artifacts[2].path')
check "a skipped artifact keeps a null path" "null" "$OUT"

OUT=$(wf mark software-architect a9 done); RC=$?
check "mark on an unknown id is a usage error" "2" "$RC"

OUT=$(wf mark software-architect a1 bogus); RC=$?
check "mark rejects an unknown status" "2" "$RC"

OUT=$(wf mark missing-run a1 done); RC=$?
check "mark on a missing manifest exits 1" "1" "$RC"
```

- [ ] **Step 2: Run the tests to verify they fail**

```bash
bash plugins/deep/scripts/tests/deep-workflow-test.sh
```

Expected: the 28 Task 1 cases still pass; the 27 new cases fail (`add` and `mark` fall through to `_usage`, so most report `2` where something else was expected).

- [ ] **Step 3: Implement `add` and `mark`**

In `plugins/deep/scripts/deep-workflow.sh`, add these two functions after `_init`:

```bash
# Append one artifact, assigning the next aN id. Prints the id so the caller
# can mark it later without re-reading the manifest.
_add() {
  local slug="$1" json="$2" file manifest next_id updated artifact
  _require_object "$json"
  file=$(_wf_path "$slug")
  # `|| exit 1`, always: _wf_read's own `exit 1` fires inside the command
  # substitution's subshell, which sets $? and nothing else. Without this the
  # run continues with an empty manifest and writes garbage over it.
  manifest=$(_wf_read "$slug") || exit 1

  # Highest existing numeric suffix + 1, so ids stay unique even if an
  # artifact is ever removed by hand.
  next_id="a$(printf '%s' "$manifest" | jq '
    [.artifacts[]?.id | ltrimstr("a") | tonumber?] | (max // 0) + 1')"

  # Validate after the read, so a missing manifest is reported as a missing
  # manifest (exit 1) rather than as a shape error.
  artifact=$(_normalize_artifact "$json") || exit 2

  updated=$(printf '%s' "$manifest" | jq \
    --argjson a "$artifact" \
    --arg id "$next_id" \
    --arg now "$(_now)" \
    '.artifacts += [$a + {id: $id}] | .updated_at = $now')
  _atomic_write "$file" "$updated"
  printf '%s\n' "$next_id"
}

# Repo-relative form for the manifest. Both producers of an artifact path
# print absolute paths, and an absolute path in a committed manifest would
# hard-code one machine's home directory.
_relativize() {
  local p="${1:-}"
  case "$p" in
    "")             printf '' ;;
    "$DEEP_ROOT"/*) printf '%s' "${p#"$DEEP_ROOT"/}" ;;
    *)              printf '%s' "$p" ;;
  esac
}

_mark() {
  local slug="$1" id="$2" status="$3" path="${4:-}" note="${5:-}"
  case "$status" in
    pending|done|skipped) ;;
    *)
      echo "deep-workflow: unknown status '$status' (expected pending, done, or skipped)" >&2
      exit 2
      ;;
  esac

  local file manifest updated
  file=$(_wf_path "$slug")
  manifest=$(_wf_read "$slug") || exit 1

  if ! printf '%s' "$manifest" | jq -e --arg id "$id" \
      'any(.artifacts[]?; .id == $id)' >/dev/null; then
    echo "deep-workflow: no artifact '$id' in run '$slug'" >&2
    exit 2
  fi

  local rel
  rel=$(_relativize "$path")

  updated=$(printf '%s' "$manifest" | jq \
    --arg id "$id" \
    --arg st "$status" \
    --arg p "$rel" \
    --arg n "$note" \
    --arg now "$(_now)" \
    '.artifacts |= map(
       if .id == $id then
         .status = $st
         | (if ($p | length) > 0 then .path = $p else . end)
         | (if ($n | length) > 0 then .note = $n else . end)
       else . end)
     | .updated_at = $now')
  _atomic_write "$file" "$updated"
}
```

Extend `_usage`:

```bash
  add <slug> <artifact-json>      append an artifact; prints the assigned id
  mark <slug> <id> <status> [path] [note]
                                  set status/path/note; exit 2 on unknown id
```

Extend the dispatch `case`:

```bash
  add)   [ $# -eq 3 ] || _usage; _add "$2" "$3" ;;
  mark)  [ $# -ge 4 ] && [ $# -le 6 ] || _usage; _mark "$2" "$3" "$4" "${5:-}" "${6:-}" ;;
```

- [ ] **Step 4: Run the tests to verify they pass**

```bash
bash plugins/deep/scripts/tests/deep-workflow-test.sh
```

Expected: `Results: 55 passed, 0 failed`.

- [ ] **Step 5: Run shellcheck**

```bash
shellcheck plugins/deep/scripts/deep-workflow.sh
```

Expected: no output.

- [ ] **Step 6: Commit**

```bash
git add plugins/deep/scripts/deep-workflow.sh plugins/deep/scripts/tests/deep-workflow-test.sh
git commit -m "feat(deep): add deep-workflow.sh add and mark

add assigns the next aN id from the highest existing suffix and prints it.
mark relativizes paths against the project root, because both producers
print absolute paths and the manifest is a committable file."
```

---

## Task 3: `next`, `done`, `paths`, `complete`, `list`

**Files:**
- Modify: `plugins/deep/scripts/deep-workflow.sh`
- Test: `plugins/deep/scripts/tests/deep-workflow-test.sh`

**Interfaces:**
- Consumes: `_wf_read`, `_wf_path`, `_wf_dir`, `_atomic_write`, `_now` from Task 1; `_relativize` from Task 2 (`complete` uses it for the component path); the artifact shape `add`/`mark` write in Task 2.
- Produces: `next <slug>` prints one artifact object as JSON, exit 1 when none pending — this is the research loop's iterator. `done <slug>` prints every `done` artifact as a JSON array with **absolute** paths. `paths <slug>` prints one absolute path per line. `complete <slug> [component-path]` writes silently, recording the generated component when given one. `list` prints `<slug>\t<subject>\t<done>/<total>` per in-progress run.

`done` is the read side of the relative/absolute split. The manifest stores repo-relative paths because it is a committable file — an absolute path there would bake in one machine's home directory. But every *consumer* has to open the file. Rather than have `deep-generate` concatenate a root it cannot ask for (`deep-config.sh` exposes no `root` subcommand; `DEEP_ROOT` escapes only by sourcing), the conversion lives here, once.

- [ ] **Step 1: Write the failing tests**

Append to the test file, again **before** `# --- dispatch ---`:

```bash
# --- next -------------------------------------------------------------------

new_root
wf init software-architect "$(manifest_json)" >/dev/null
wf add software-architect \
  '{"kind":"report","subject":"event-driven architecture tradeoffs","slug":"event-driven-architecture-tradeoffs","status":"pending","path":null,"note":"supporting"}' >/dev/null
wf add software-architect \
  '{"kind":"report","subject":"platform team topologies","slug":"platform-team-topologies","status":"pending","path":null,"note":"supporting"}' >/dev/null

OUT=$(wf next software-architect | jq -r '.id'); RC=$?
check "next returns the first pending artifact" "a1" "$OUT"

wf mark software-architect a1 done "out/software-architect.json"
OUT=$(wf next software-architect | jq -r '.id'); RC=$?
check "next skips a done artifact" "a2" "$OUT"

wf mark software-architect a2 skipped "" "not needed"
OUT=$(wf next software-architect | jq -r '.id'); RC=$?
check "next skips a skipped artifact" "a3" "$OUT"

OUT=$(wf next software-architect | jq -r '.subject'); RC=$?
check "next returns the whole artifact object" "platform team topologies" "$OUT"

wf mark software-architect a3 done "out/research/platform-team-topologies.json"
OUT=$(wf next software-architect); RC=$?
check "next exits 1 when nothing is pending" "1" "$RC"
check "next prints nothing when nothing is pending" "" "$OUT"

OUT=$(wf next missing-run); RC=$?
check "next on a missing manifest exits 1" "1" "$RC"

# --- done and paths ---------------------------------------------------------

OUT=$(wf paths software-architect | tr '\n' ' '); RC=$?
check "paths lists only done artifacts, in order, absolutized" \
  "$WORK/out/software-architect.json $WORK/out/research/platform-team-topologies.json " "$OUT"

OUT=$(wf paths missing-run); RC=$?
check "paths on a missing manifest exits 1" "1" "$RC"

OUT=$(wf done software-architect | jq -r 'length')
check "done returns only the done artifacts" "2" "$OUT"

OUT=$(wf done software-architect | jq -r '.[0].path')
check "done absolutizes a repo-relative path" \
  "$WORK/out/software-architect.json" "$OUT"

OUT=$(wf done software-architect | jq -r '.[0].note')
check "done carries the whole artifact, not just the path" "primary" "$OUT"

OUT=$(wf done software-architect | jq -r '[.[].status] | unique | .[0]')
check "done never includes a skipped artifact" "done" "$OUT"

# An artifact marked done with no path must not become the bare project root.
wf add software-architect \
  '{"kind":"report","subject":"pathless","slug":"pathless","status":"pending","path":null,"note":"supporting"}' >/dev/null
wf mark software-architect a4 done
OUT=$(wf done software-architect | jq -r '.[2].path')
check "done leaves a null path null" "null" "$OUT"
OUT=$(wf paths software-architect | wc -l | tr -d ' ')
check "paths omits an artifact with no path" "2" "$OUT"
wf mark software-architect a4 skipped "" "test fixture"

OUT=$(wf done missing-run); RC=$?
check "done on a missing manifest exits 1" "1" "$RC"

# --- list -------------------------------------------------------------------

OUT=$(wf list | wc -l | tr -d ' '); RC=$?
check "list shows the one in_progress run" "1" "$OUT"

OUT=$(wf list | cut -f3); RC=$?
check "list counts done over total" "2/3" "$OUT"

OUT=$(wf list | cut -f2); RC=$?
check "list carries the subject" "Software Architect" "$OUT"

# --- complete ---------------------------------------------------------------

OUT=$(wf complete software-architect); RC=$?
check "complete succeeds" "0" "$RC"

OUT=$(wf read software-architect | jq -r '.status')
check "complete set the run status" "complete" "$OUT"

OUT=$(wf read software-architect | jq -r '.component // "absent"')
check "complete without a component leaves the field unset" "absent" "$OUT"

OUT=$(wf list | wc -l | tr -d ' '); RC=$?
check "a complete run drops out of list" "0" "$OUT"

OUT=$(wf complete missing-run); RC=$?
check "complete on a missing manifest exits 1" "1" "$RC"

# An archived predecessor must never appear in list.
wf init software-architect "$(manifest_json)" >/dev/null
OUT=$(wf list | wc -l | tr -d ' '); RC=$?
check "list ignores archive files" "1" "$OUT"

# The generated component is part of the run's record, and it arrives as an
# absolute path from deep-generate's COMPONENT: line.
OUT=$(wf complete software-architect \
  "$WORK/out/.claude/agents/software-architect.md"); RC=$?
check "complete accepts a component path" "0" "$RC"
OUT=$(wf read software-architect | jq -r '.component')
check "complete records the component, relativized" \
  "out/.claude/agents/software-architect.md" "$OUT"
OUT=$(wf read software-architect | jq -r '.status')
check "complete with a component still completes the run" "complete" "$OUT"

# --- argument guards --------------------------------------------------------

# Every subcommand rejects a wrong argument count rather than guessing.
OUT=$(wf path a b); RC=$?
check "path rejects an extra argument" "2" "$RC"
OUT=$(wf init software-architect); RC=$?
check "init rejects a missing manifest argument" "2" "$RC"
OUT=$(wf read); RC=$?
check "read rejects a missing slug" "2" "$RC"
OUT=$(wf list extra); RC=$?
check "list rejects any argument" "2" "$RC"
OUT=$(wf add software-architect '{}' extra); RC=$?
check "add rejects an extra argument" "2" "$RC"
OUT=$(wf mark software-architect a1 done p n extra); RC=$?
check "mark rejects a seventh argument" "2" "$RC"
OUT=$(wf next); RC=$?
check "next rejects a missing slug" "2" "$RC"
OUT=$(wf paths software-architect extra); RC=$?
check "paths rejects an extra argument" "2" "$RC"
OUT=$(wf complete); RC=$?
check "complete rejects a missing slug" "2" "$RC"
OUT=$(wf done software-architect extra); RC=$?
check "done rejects an extra argument" "2" "$RC"
OUT=$(wf complete software-architect a b); RC=$?
check "complete rejects a fourth argument" "2" "$RC"
```

- [ ] **Step 2: Run the tests to verify they fail**

```bash
bash plugins/deep/scripts/tests/deep-workflow-test.sh
```

Expected: 55 pass, the 39 new cases fail.

- [ ] **Step 3: Implement the four subcommands**

Add after `_mark`:

```bash
# The research loop's iterator: first artifact still pending, or exit 1.
_next() {
  local manifest artifact
  manifest=$(_wf_read "$1") || exit 1
  artifact=$(printf '%s' "$manifest" | jq -c '
    [.artifacts[]? | select(.status == "pending")] | .[0] // empty')
  [ -n "$artifact" ] || exit 1
  printf '%s\n' "$artifact"
}

# Every done artifact, whole, with `path` absolutized against DEEP_ROOT. The
# manifest stores repo-relative paths so it stays committable; a consumer needs
# a path it can open. A null path stays null — an artifact marked done without
# one must not resolve to the bare project root.
_done() {
  local manifest
  manifest=$(_wf_read "$1") || exit 1
  printf '%s' "$manifest" | jq -c --arg root "$DEEP_ROOT" '
    [ .artifacts[]? | select(.status == "done")
      | .path = (if (.path // "") == "" then .path
                 elif (.path | startswith("/")) then .path
                 else $root + "/" + .path
                 end) ]'
}

# Derived from `done`, so the two can never disagree about a path. Substitution
# plus `|| exit 1` rather than a pipe: `_done`'s exit fires in a subshell either
# way, and on the left of a pipe the status would depend on `pipefail` staying
# set. Same rule as `_add`.
_paths() {
  local artifacts
  artifacts=$(_done "$1") || exit 1
  printf '%s' "$artifacts" | jq -r '.[].path // empty'
}

# The optional component path is what deep-generate's COMPONENT: line reported.
# Recording it here is what makes the kept manifest a complete audit record of
# the run: the research it did and the thing it produced.
_complete() {
  local slug="$1" component="${2:-}" file manifest updated rel
  file=$(_wf_path "$slug")
  manifest=$(_wf_read "$slug") || exit 1
  rel=$(_relativize "$component")
  updated=$(printf '%s' "$manifest" | jq \
    --arg now "$(_now)" \
    --arg c "$rel" \
    '.status = "complete"
     | .updated_at = $now
     | (if ($c | length) > 0 then .component = $c else . end)')
  _atomic_write "$file" "$updated"
}

# One line per in-progress run. Archives are named <slug>.<stamp>.json and a
# slug never contains a dot, so a two-dot basename is an archive.
_list() {
  local dir file base
  dir=$(_wf_dir)
  [ -d "$dir" ] || return 0
  for file in "$dir"/*.json; do
    [ -f "$file" ] || continue
    base=$(basename "$file" .json)
    case "$base" in *.*) continue ;; esac
    jq -r --arg slug "$base" '
      select(.status == "in_progress")
      | [$slug,
         (.subject // ""),
         ([.artifacts[]? | select(.status == "done")] | length | tostring)
           + "/" + ((.artifacts // []) | length | tostring)]
      | @tsv' "$file" 2>/dev/null || true
  done
}
```

Extend `_usage`:

```bash
  next <slug>                     print the first pending artifact; exit 1 if none
  done <slug>                     print every done artifact as JSON, paths absolute
  paths <slug>                    print the absolute path of every done artifact
  complete <slug> [component-path]
                                  mark the run complete; record the component
  list                            one line per in_progress run: slug, subject, done/total
```

Extend the dispatch `case`:

```bash
  next)      [ $# -eq 2 ] || _usage; _next "$2" ;;
  done)      [ $# -eq 2 ] || _usage; _done "$2" ;;
  paths)     [ $# -eq 2 ] || _usage; _paths "$2" ;;
  complete)  { [ $# -eq 2 ] || [ $# -eq 3 ]; } || _usage; _complete "$2" "${3:-}" ;;
  list)      [ $# -eq 1 ] || _usage; _list ;;
```

- [ ] **Step 4: Run the tests to verify they pass**

```bash
bash plugins/deep/scripts/tests/deep-workflow-test.sh
```

Expected: `Results: 94 passed, 0 failed`.

- [ ] **Step 5: Run shellcheck and the plugin validator**

```bash
shellcheck plugins/deep/scripts/deep-workflow.sh
bash plugins/deep/tests/validate.sh
```

Expected: shellcheck silent; validate.sh reports `All checks passed.` (it does not know about the new script yet — that lands in Task 8).

- [ ] **Step 6: Commit**

```bash
git add plugins/deep/scripts/deep-workflow.sh plugins/deep/scripts/tests/deep-workflow-test.sh
git commit -m "feat(deep): add deep-workflow.sh next, paths, complete, and list

next is the research loop's iterator and exits 1 when the plan is
exhausted. list filters archives by basename: a slug never contains a dot,
so <slug>.<stamp>.json is recognizable without a naming registry."
```

---

## Task 4: `deep-artifact.sh component-path`

**Files:**
- Modify: `plugins/deep/scripts/deep-artifact.sh`
- Test: `plugins/deep/scripts/tests/deep-artifact-test.sh`

**Interfaces:**
- Consumes: `DEEP_ROOT` from the already-sourced `deep-config.sh`.
- Produces: `component-path <kind> <type> <slug> [name]` where `kind` is `plugin|project|user|path|none` and `type` is `agent|skill|reference`. Prints one absolute path. Task 6's `deep-generate` is the only caller.

- [ ] **Step 1: Write the failing tests**

Append to `plugins/deep/scripts/tests/deep-artifact-test.sh`, immediately **before** the `# --- hygiene ---` section:

```bash
# --- component-path ---------------------------------------------------------

mkdir -p "$WORK/plugins/deep"

OUT=$(art component-path plugin agent software-architect deep); RC=$?
check "plugin agent path" "$WORK/plugins/deep/agents/software-architect.md" "$OUT"

OUT=$(art component-path plugin skill software-architect deep); RC=$?
check "plugin skill path" "$WORK/plugins/deep/skills/software-architect/SKILL.md" "$OUT"

OUT=$(art component-path plugin reference software-architect deep); RC=$?
check "plugin reference path" "$WORK/plugins/deep/references/software-architect.md" "$OUT"

OUT=$(art component-path project agent software-architect); RC=$?
check "project agent path" "$WORK/.claude/agents/software-architect.md" "$OUT"

OUT=$(art component-path project skill software-architect); RC=$?
check "project skill path" "$WORK/.claude/skills/software-architect/SKILL.md" "$OUT"

OUT=$(art component-path project reference software-architect); RC=$?
check "project reference path" "$WORK/.claude/references/software-architect.md" "$OUT"

OUT=$(art component-path project agent software-architect ignored); RC=$?
check "project ignores a name argument" "$WORK/.claude/agents/software-architect.md" "$OUT"

OUT=$(art component-path user agent software-architect); RC=$?
check "user agent path is absolute under HOME" \
  "$HOME/.claude/agents/software-architect.md" "$OUT"

OUT=$(art component-path user skill software-architect); RC=$?
check "user skill path" "$HOME/.claude/skills/software-architect/SKILL.md" "$OUT"

OUT=$(art component-path user reference software-architect); RC=$?
check "user reference path" "$HOME/.claude/references/software-architect.md" "$OUT"

OUT=$(art component-path path agent software-architect /tmp/deep-dest); RC=$?
check "an absolute path destination is used as given" \
  "/tmp/deep-dest/software-architect.md" "$OUT"

OUT=$(art component-path path skill software-architect /tmp/deep-dest); RC=$?
check "path skill nests a SKILL.md" \
  "/tmp/deep-dest/software-architect/SKILL.md" "$OUT"

OUT=$(art component-path path reference software-architect docs/research); RC=$?
check "a relative path destination resolves against the project root" \
  "$WORK/docs/research/software-architect.md" "$OUT"

OUT=$(art component-path none agent software-architect); RC=$?
check "kind none has no path to derive" "2" "$RC"

OUT=$(art component-path none skill software-architect); RC=$?
check "kind none is an error for every type" "2" "$RC"

OUT=$(art component-path none reference software-architect); RC=$?
check "kind none is an error for reference too" "2" "$RC"

OUT=$(art component-path plugin agent software-architect); RC=$?
check "plugin without a name is a usage error" "2" "$RC"

OUT=$(art component-path plugin agent software-architect nonexistent); RC=$?
check "plugin naming a missing directory is a usage error" "2" "$RC"

OUT=$(art component-path path agent software-architect); RC=$?
check "path without a directory is a usage error" "2" "$RC"

OUT=$(art component-path bogus agent software-architect); RC=$?
check "an unknown destination kind is a usage error" "2" "$RC"

OUT=$(art component-path project bogus software-architect); RC=$?
check "an unknown component type is a usage error" "2" "$RC"

OUT=$(art component-path project agent); RC=$?
check "component-path with too few arguments is a usage error" "2" "$RC"
```

- [ ] **Step 2: Run the tests to verify they fail**

```bash
bash plugins/deep/scripts/tests/deep-artifact-test.sh
```

Expected: the existing cases pass; the 22 new ones fail with `2` (the dispatch falls through to `_usage`) where a path was expected.

- [ ] **Step 3: Implement `component-path`**

In `plugins/deep/scripts/deep-artifact.sh`, add after `_path`:

```bash
# Where a generated component lands. Four destinations write and one does
# not: `none` is deep-generate's "display only" option, which has no path by
# definition. Paths are absolute, matching `path`.
_component_path() {
  local kind="$1" type="$2" slug="$3" name="${4:-}" base
  case "$kind" in
    plugin)
      if [ -z "$name" ]; then
        echo "deep-artifact: destination 'plugin' needs a plugin name" >&2
        exit 2
      fi
      base="$DEEP_ROOT/plugins/$name"
      if [ ! -d "$base" ]; then
        echo "deep-artifact: no plugin directory at '$base'" >&2
        exit 2
      fi
      ;;
    project) base="$DEEP_ROOT/.claude" ;;
    user)    base="$HOME/.claude" ;;
    path)
      if [ -z "$name" ]; then
        echo "deep-artifact: destination 'path' needs a directory" >&2
        exit 2
      fi
      case "$name" in
        /*) base="$name" ;;
        *)  base="$DEEP_ROOT/$name" ;;
      esac
      ;;
    none)
      echo "deep-artifact: destination 'none' writes nothing — do not ask for a path" >&2
      exit 2
      ;;
    *)
      echo "deep-artifact: unknown destination kind '$kind'" >&2
      exit 2
      ;;
  esac

  # A named directory is the destination itself; the others have the
  # conventional agents/ skills/ references/ layout underneath them.
  if [ "$kind" = "path" ]; then
    case "$type" in
      agent|reference) printf '%s\n' "$base/$slug.md" ;;
      skill)           printf '%s\n' "$base/$slug/SKILL.md" ;;
      *)
        echo "deep-artifact: unknown component type '$type'" >&2
        exit 2
        ;;
    esac
    return 0
  fi

  case "$type" in
    agent)     printf '%s\n' "$base/agents/$slug.md" ;;
    skill)     printf '%s\n' "$base/skills/$slug/SKILL.md" ;;
    reference) printf '%s\n' "$base/references/$slug.md" ;;
    *)
      echo "deep-artifact: unknown component type '$type'" >&2
      exit 2
      ;;
  esac
}
```

Extend `_usage`'s heredoc, after the `path` line:

```bash
  component-path <kind> <type> <slug> [name]
                                            plugin|project|user|path|none x agent|skill|reference
```

Extend the dispatch `case`, after `path)`:

```bash
  component-path) [ $# -ge 4 ] && [ $# -le 5 ] || _usage; _component_path "$2" "$3" "$4" "${5:-}" ;;
```

- [ ] **Step 4: Run the tests to verify they pass**

```bash
bash plugins/deep/scripts/tests/deep-artifact-test.sh
```

Expected: all cases pass, `0 failed`.

- [ ] **Step 5: Run shellcheck**

```bash
shellcheck plugins/deep/scripts/deep-artifact.sh plugins/deep/scripts/tests/deep-artifact-test.sh
```

Expected: no output.

- [ ] **Step 6: Commit**

```bash
git add plugins/deep/scripts/deep-artifact.sh plugins/deep/scripts/tests/deep-artifact-test.sh
git commit -m "feat(deep): derive component destinations in deep-artifact.sh

component-path resolves a generated component's path for a marketplace
plugin, the repo's .claude/, the user's ~/.claude/, or a named directory.
It lives here because deep-generate needs it whether or not a workflow
ran, and this script is already the only slug-to-path authority."
```


---

## Task 5: `--in-workflow` and `--refresh` on the research skills

**Files:**
- Modify: `plugins/deep/skills/deep-profession/SKILL.md` (frontmatter, Invocation, Step 2, Step 6)
- Modify: `plugins/deep/skills/deep-research/SKILL.md` (frontmatter, Invocation, Step 2, Step 5)
- Verify: `plugins/deep/tests/validate.sh` plus the greps in Step 5

**Interfaces:**
- Consumes: nothing new — both skills already resolve config in their Step 1.
- Produces: two flags on each skill. `--in-workflow` suppresses the Step 2 cache prompt and the terminal scaffold offer, and makes the skill print `ARTIFACT: <path>` as its final line. `--refresh` forces regeneration on a cache hit. Task 7's workflow passes both and reads the `ARTIFACT:` line.

Both files are doc-only: no tool, script, or dependency changes. There is no unit test for skill prose, so Step 5's greps are the verification.

- [ ] **Step 1: Update `deep-profession` frontmatter and Invocation**

Replace the `argument-hint` line in the frontmatter. **Leave `version` alone** —
skill-level versions do not move in this repo (every skill in both plugins is
`0.1.0`, and commits `10ca708`, `a6df375`, and `4548c30` all changed skill bodies
without bumping). The plugin version in Task 8 is the one that moves; nothing
reads a skill's `version` beyond `validate.sh` checking it exists.

````yaml
argument-hint: "<profession> [--live] [--depth standard|comprehensive] [--in-workflow] [--refresh]"
````

Append two bullets to the `Arguments:` list under `## Invocation`:

````markdown
- `--in-workflow` — this run is a stage of `deep:deep-workflow`. Suppresses the
  cache prompt in Step 2 and the scaffold offer in Step 6, and prints the
  artifact path as the final line so the workflow can record it. Not meant to be
  passed by hand.
- `--refresh` — regenerate even when a cached profile exists. Accepted and
  ignored under `--in-workflow`, where this skill always regenerates; without
  `--in-workflow`, Step 2's prompt already offers a refresh. It is kept so one
  flag means the same thing to both research skills.
````

- [ ] **Step 2: Make `deep-profession` Step 2 honor the flags**

In `## Step 2 — Derive Slug and Check Cache`, keep the `bash` block as-is. Replace everything from `` `check` exits 0 `` through the last `If "Refresh full profile"` line with:

````markdown
`check` exits 0 and prints `generated_at` on a hit, exits 1 on a miss, and
never writes.

**Under `--in-workflow`, do not prompt, and do not short-circuit on the cache.**
Proceed and generate, whether or not `check` exited 0, and whether or not
`--refresh` was passed. Every block is regenerated, so a partial profile comes
back complete.

The cache decision belongs entirely to the workflow, which asked before
invoking this skill and checked more than existence: for a profession it also
requires the profile to carry `persona`, `blueprint`, and `checklists`. A
`check`-only short-circuit here would defeat that. `check` exits 0 on any file
that exists and parses, so a profile left by a standalone `deep:deep-persona`
run — persona, no blueprint, no checklists — would satisfy it. The workflow
correctly calls that a **miss** and invokes this skill to fill the gaps; if this
skill then answered "using cached profile" and skipped to Step 6, it would print
an `ARTIFACT:` line for a gutted profile, the workflow would record it `done`,
and a component would be generated from it with no error anywhere.

When the workflow means "use what is on disk", it does not invoke this skill at
all — it records the existing artifact itself. So a cache hit here is either
irrelevant or a partial profile that must be filled.

Without `--in-workflow`, show the standalone prompt on a hit:

```
Found existing profile for "<profession>" (generated YYYY-MM-DD).
○  Use cached profile
○  Refresh full profile (regenerate all sections)
○  Refresh specific sections only
○  Cancel
```

If "Use cached": skip to Step 6 (terminal summary).
If "Refresh specific sections": ask which sections to regenerate — persona /
blueprint / checklists — then skip the others in Step 5.
If "Refresh full profile": proceed normally, overwriting all sections.

"Refresh specific sections only" has no `--in-workflow` equivalent, by design:
the workflow's pre-gate is kind-agnostic and offers two choices. Inside a run,
the review gate's "Regenerate this artifact" is the full-refresh path; a user who
wants section-level control invokes this skill directly.
````

- [ ] **Step 3: Make `deep-profession` Step 6 honor `--in-workflow`**

In `## Step 6 — Terminal Summary`, cut the last two `○` lines out of the fenced summary so it ends after the `Files written:` list, then replace the sentence below the fence with:

````markdown
**Under `--in-workflow`, stop here** — the workflow owns the scaffold decision at
its own final gate. Print one more line, exactly this shape, as the last thing
the skill outputs:

```
ARTIFACT: <path>
```

`<path>` is the **absolute** path `bash "$DA" path profile "$SLUG"` printed in
Step 2 — not a `<output_dir>/...` string assembled by hand. `output_dir` may be
configured relative or absolute, so a hand-built path is sometimes repo-relative
and sometimes not, and the reader cannot tell which it got.

The workflow reads that line to record the artifact, and `mark` relativizes it.
Invoking a skill returns no value, so the path travels through the conversation.

Without `--in-workflow`, offer the scaffold:

```
Want to scaffold a plugin component from this profile?
○  Run deep:deep-generate --from <path>
○  No thanks
```

If the user selects the first option, invoke `deep:deep-generate` with
`--from <path>`, where `<path>` is what `bash "$DA" path profile "$SLUG"`
printed.
````

**Note for whoever applies this edit — do not paste this paragraph into the
file.** The skill's current text says `deep:generate`, which resolves to
nothing: the directory is `deep-generate`, so the name is
`deep:deep-generate`. That is why the replacement above changes the name. The
same correction applies to the sentence below the fence in the existing file.

- [ ] **Step 4: Apply the same three edits to `deep-research`**

Identical changes in `plugins/deep/skills/deep-research/SKILL.md`, substituting report/topic for profile/profession:

- Frontmatter: `argument-hint: "<topic> [--live] [--depth standard|comprehensive] [--in-workflow] [--refresh]"`.
  `version` stays `0.1.0`.
- The same two `Arguments:` bullets, saying "report" rather than "profile", and
  pointing at Step 2 and Step 5 (this skill has five steps, not six).
- Step 2: under `--in-workflow` with a hit and no `--refresh`, print
  `Using cached report for "<topic>" (generated YYYY-MM-DD).` and skip to Step 5;
  with `--refresh`, regenerate. Without `--in-workflow`, keep the existing
  three-option prompt (`Use cached report` / `Refresh (overwrite)` / `Cancel`)
  verbatim. Do **not** add the section-level paragraph — a report is written in
  one `write`, so there is no partial-refresh capability to discuss.

  **Keep the cache short-circuit here, unlike `deep-profession`.** The asymmetry
  is real, not an oversight: a report is written in one `write`, so
  "exists and parses" *is* "complete", and `check` answers the whole question —
  the workflow's own report pre-gate is that identical test. A profile is
  written by three sub-skills into three blocks, so `check` answers a third of
  it, which is why the profession short-circuit had to go. Neither branch is
  reachable from a workflow run (on a hit the pre-gate records the artifact
  itself or passes `--refresh`); the difference is what a future caller would
  get if it reached one.
- Step 5: the same `deep:generate` → `deep:deep-generate` correction, in both
  the `○` line and the sentence below it (`deep-research/SKILL.md:152` and
  `:156`).
- Step 5: under `--in-workflow`, drop the scaffold offer and end with
  `ARTIFACT: <path>`, where `<path>` is the absolute path
  `bash "$DA" path report "$SLUG"` printed — same rule and same reason as above.

- [ ] **Step 5: Verify every change landed**

```bash
for f in plugins/deep/skills/deep-profession/SKILL.md plugins/deep/skills/deep-research/SKILL.md; do
  echo "== $f"
  echo "in-workflow: $(grep -c -- '--in-workflow' "$f")   # expect >= 5"
  echo "refresh:     $(grep -c -- '--refresh' "$f")       # expect >= 3"
  echo "ARTIFACT:    $(grep -c '^ARTIFACT: ' "$f")        # expect 1"
  echo "version:     $(grep -c 'version: 0.1.0' "$f")     # expect 1 — unchanged"
  echo "dead name:   $(grep -c 'deep:generate' "$f")        # expect 0"
done
bash plugins/deep/tests/validate.sh
```

Expected: every count at or above its floor, `dead name` zero in both files, and
`All checks passed.`

- [ ] **Step 6: Commit**

```bash
git add plugins/deep/skills/deep-profession/SKILL.md plugins/deep/skills/deep-research/SKILL.md
git commit -m "feat(deep): add --in-workflow and --refresh to the research skills

Under --in-workflow both skills stop prompting about the cache and stop
offering to scaffold — the workflow gates both — and print an ARTIFACT:
line instead. That line is how the path reaches a caller that invoked them
through the Skill tool and therefore gets no return value."
```

---

## Task 6: `deep-generate` — `--from-manifest` and the destination prompt

**Files:**
- Modify: `plugins/deep/skills/deep-generate/SKILL.md` (frontmatter, Invocation, Steps 1, 2, 3, 5)

**Interfaces:**
- Consumes: `deep-workflow.sh done` from Task 3, for the completed artifacts with absolute paths and their `subject`/`note` fields; the manifest itself with `jq` for `run_id` and `goal`; `deep-artifact.sh component-path` from Task 4. It reads whole artifacts through `done` rather than `paths` because it needs each one's `subject` and `note`, not just its path.
- Produces: `--from-manifest <path>`, mutually exclusive with `--from`. Task 7's Stage 8 is the only automated caller; the flag is also usable by hand.

- [ ] **Step 1: Fix the skill's own name, then update frontmatter and Invocation**

`plugins/deep/skills/deep-generate/SKILL.md:13` titles the skill `# deep:generate`,
which is not what it is called — the directory is `deep-generate`, and its own
`## Invocation` block a few lines below already says `/deep:deep-generate`. Change
the heading to:

````markdown
# deep:deep-generate
````

Then, when the task is done, confirm the name is gone from the whole plugin:

```bash
grep -rn 'deep:generate' plugins/deep/ || echo "clean"
```

Expected: `clean`. (Historical plans under `docs/superpowers/plans/` keep the old
spelling; they are a record of what was written, not instructions.)

Frontmatter — `argument-hint` only:

````yaml
argument-hint: "[--from <profile-or-report.json>] [--from-manifest <manifest.json>] [--type agent|skill|reference]"
````

**Do not touch any `version` line in this file.** There are three
(`deep-generate/SKILL.md:8`, `:156`, `:198`) and only the first is this skill's
own — the other two are inside the agent and skill templates it *generates*.
Editing one of those stamps every component the plugin ever produces with a
version it made up. Skill versions do not move here anyway; Task 8 bumps the
plugin.

Add a line to the fenced examples under `## Invocation`:

````
/deep:deep-generate --from-manifest research/.deep-workflow/software-architect.json
````

Replace the `Arguments:` list:

````markdown
Arguments:
- `--from <path>` — path to a profession profile or research report JSON
- `--from-manifest <path>` — path to a `deep-workflow` run manifest; the whole
  run grounds one component. Mutually exclusive with `--from`
- `--type agent|skill|reference` — what to generate (if omitted, ask
  interactively, or take it from the manifest's `goal.type`)

Exactly one of `--from` and `--from-manifest` is required. Given both, stop:

```
ERROR: --from and --from-manifest are mutually exclusive.
Pass one source: a single artifact, or a run manifest.
```
````

- [ ] **Step 2: Extend Step 1 to load a manifest**

Append to `## Step 1 — Load Source File`, after the existing `ERROR:` block and its `Stop.`:

````markdown
### With `--from-manifest`

Read the manifest and collect its completed artifacts:

```bash
DW="${CLAUDE_PLUGIN_ROOT}/scripts/deep-workflow.sh"
SLUG=$(jq -r '.run_id' "$MANIFEST")
DONE=$(bash "$DW" done "$SLUG")
```

`done` returns the completed artifacts with **absolute** paths, so they can be
read directly. Do not filter `.artifacts` out of the manifest by hand: the paths
stored there are repo-relative and there is no way here to resolve them —
`deep-config.sh` has no `root` subcommand and `DEEP_ROOT` is only exposed by
sourcing. If `done` exits 1 the manifest is not in the canonical location
(`<output_dir>/.deep-workflow/<run_id>.json`):

```
ERROR: <path> is not a deep-workflow manifest in this project.
```
Stop.

If `DONE` is empty:

```
ERROR: This run has no completed research to generate from.
Resume it with deep:deep-workflow --resume <run_id> and research at least one
artifact first.
```
Stop.

The **primary source** is the `done` artifact whose `note` is `primary`, or the
first `done` artifact when none is noted. It drives the component's name, its
description, and the template Step 4 selects — so an agent from a
profession-primary run uses the "Agent from profession profile" template
unchanged. Read its `path` — already absolute, straight from `done` — and detect
the source type exactly as `--from` does.

Every other `done` artifact is a **supporting source**. Read each, and render one
extra section into whichever template Step 4 picks, placed last:

```markdown
## Supporting Knowledge

### <artifact subject>

<that artifact's summary>

- <key finding>
- <key finding>
```

One `###` subsection per supporting artifact, in manifest order, each carrying
its own `summary` and `key_findings`. A `skipped` artifact is not a supporting
source — only `done` artifacts are.

The component slug is the **primary source's** slug, which is the manifest's
`run_id`. Do not derive a new slug from the manifest's `subject`.
````

- [ ] **Step 3: Let the manifest answer Step 2, and rewrite Step 3**

At the top of `## Step 2 — Determine Output Type`, above "If `--type` was provided":

````markdown
Under `--from-manifest`: if the manifest's `goal.type` is a non-null string, use
it and skip this prompt. `null` means the workflow deliberately deferred the
choice ("Not sure yet") — ask.
````

Replace `## Step 3 — Determine Target Plugin` and its whole body with:

````markdown
## Step 3 — Determine Destination

A component does not only belong in a plugin. `deep` installs into any project,
and the common homes are a marketplace plugin, the repo's own `.claude/`
(committed, so the team gets it), the user's `~/.claude/` (personal, available in
every project), or a directory the user names.

Under `--from-manifest`: if `goal.destination.kind` is set — and `name` is set
where that kind needs one — use it and skip this prompt.

Otherwise ask. Offer `Plugin` **only** when `.claude-plugin/marketplace.json`
exists at the project root, listing one sub-option per `plugins/*` directory:

```
Where should this component go?

○  Plugin — plugins/<name>/ (one option per discovered plugin)
○  This project — .claude/ (committed; your team gets it)
○  Just me — ~/.claude/ (personal, available in every project)
○  Another directory — I'll give you a path
○  Display only — don't write anything
```

Resolve the path with the script. Never hand-write one:

```bash
DA="${CLAUDE_PLUGIN_ROOT}/scripts/deep-artifact.sh"
TARGET=$(bash "$DA" component-path "$DEST_KIND" "$TYPE" "$SLUG" "$DEST_NAME")
```

`component-path` exits 2 on an unknown kind or type, on a missing name for
`plugin` or `path`, on a `plugin` name with no `plugins/<name>/` directory, and
on `none` — which has no path by definition. On exit 2, report its message and
re-ask.

For "Display only" (`kind: none`): do not call `component-path`. Show the content
in Step 5 and stop without writing.

A **reference** document is inert wherever it lands: unlike agents and skills,
nothing loads a `references/` directory automatically. It is a document you point
a skill or agent at by path.
````

- [ ] **Step 4: Make Step 5's confirmation unambiguous**

In `## Step 5 — Show Content and Confirm`, change the `Target:` line inside the
fence to `Target: <path>`, and insert below the fence, before the existing
`If "Edit content first"` line:

````markdown
Print `<path>` relative to the project root when the target is inside it, and
**absolute** when it is not — `~/.claude/` and an absolute named directory both
land outside the repo. A "yes" must never be given to a relative path whose root
is ambiguous.

If a file already exists at the target, show its first 10 lines above the prompt
and label the write an overwrite:

```
A file already exists at <path>:

  <first 10 lines>

○  Overwrite it
○  Write to a different path
○  Cancel
```

Create parent directories only after the write is confirmed.
````

Leave the rest of Step 5 unchanged — the workflow does not bypass this gate.

- [ ] **Step 5: End with a `COMPONENT:` line**

Append to the end of the skill, after its final summary section:

````markdown
## Terminal Line

End every run with exactly one line, alone, as the last thing printed:

```
COMPONENT: /abs/path/to/what/was/written
```

or, when nothing was written — display-only, or a cancelled write:

```
COMPONENT: none
```

`deep-workflow` invokes this skill through the `Skill` tool, which returns no
value. This line is the only way the run learns what it produced, exactly as the
research skills' `ARTIFACT:` line is the only way it learns where an artifact
landed. Print it whether or not `--from-manifest` was used; a human reader can
ignore it.
````

- [ ] **Step 6: Verify**

```bash
f=plugins/deep/skills/deep-generate/SKILL.md
echo "from-manifest:   $(grep -c -- '--from-manifest' $f)        # expect >= 6"
echo "component-path:  $(grep -c 'component-path' $f)            # expect >= 3"
echo "supporting:      $(grep -c 'Supporting Knowledge' $f)      # expect 1"
echo "destination:     $(grep -c 'Determine Destination' $f)     # expect 1"
echo "terminal line:   $(grep -c '^COMPONENT: ' $f)                # expect 2"
echo "versions:        $(grep -c 'version: 0.1.0' $f)              # expect 3 — all untouched"
echo "old heading:     $(grep -c 'Determine Target Plugin' $f)   # expect 0"
bash plugins/deep/tests/validate.sh
```

Expected: counts as annotated, and `All checks passed.`

- [ ] **Step 7: Commit**

```bash
git add plugins/deep/skills/deep-generate/SKILL.md
git commit -m "feat(deep): generate from a whole run; ask for a destination

--from-manifest grounds one component in every done artifact of a run. The
primary source drives name, description, and template; the rest become a
Supporting Knowledge section, so the existing templates keep working.

Step 3 now asks where the component goes rather than which plugin. The old
question is unanswerable in a repo with no plugins/ directory, which is
most of them, so this changes standalone --from behavior too."
```

---

## Task 7: the `deep-workflow` skill

**Files:**
- Create: `plugins/deep/skills/deep-workflow/SKILL.md`

**Interfaces:**
- Consumes: `deep-config.sh` (`output-dir`, `resolve-depth`, `resolve-live`); `deep-workflow.sh` `path`, `init`, `read`, `list`, `add`, `mark`, `next`, `paths`, and `complete` from Tasks 1–3 — but **not** `done`, which only `deep-generate` calls; `deep-artifact.sh slug`, `path`, and `check` from Task 4's file; the `--in-workflow`/`--refresh` flags and `ARTIFACT:` line from Task 5; `--from-manifest` from Task 6.
- Produces: the `/deep:deep-workflow` entry point. Nothing consumes it.

This is the only file in the plugin that invokes other skills, so it is the only one carrying `Skill` in `allowed-tools`. See `docs/adr/0003-deep-workflow-invokes-sub-skills.md`.

- [ ] **Step 1: Write the skill**

Create `plugins/deep/skills/deep-workflow/SKILL.md` with exactly this content:

`````markdown
---
name: deep-workflow
description: >
  Use when the user asks to "research X and build me an agent", "walk me through
  researching X", "I want a skill for X", "do the full research workflow on X", or
  wants a guided end-to-end run from a subject to a finished plugin component.
  Classifies the subject, plans the research, runs it with a gate at each step,
  and ends by offering to scaffold one component grounded in all of it.
version: 0.1.0
argument-hint: "<subject> [--live] [--depth standard|comprehensive] [--resume <slug>]"
allowed-tools: ["Bash", "Read", "Write", "Skill", "WebSearch"]
---

# deep:deep-workflow

Orchestrates a whole research run: classify the subject, ask what it is for, plan
the artifacts, research them one at a time behind gates, then offer to generate a
component grounded in every one of them.

The run lives in a manifest on disk, so it survives a cleared session — and,
just as importantly, survives its own sub-skills. This skill invokes
`deep-profession`, `deep-research`, and `deep-generate` through the `Skill` tool
rather than restating them. `Skill` returns no value: it loads the sub-skill's
instructions into this conversation. Two rules follow, and both are load-bearing:

1. Sub-skills are invoked with `--in-workflow`, so their own cache prompt and
   scaffold offer stay out of the run. This skill gates both itself.
2. After every sub-skill returns, **re-read the manifest** before deciding
   anything. The sub-skill just spent a long stretch of context on its own steps;
   the manifest, not recall, is the authority on what the run is and what is left.

## Invocation

```
/deep:deep-workflow "Software Architect"
/deep:deep-workflow "distributed systems consensus" --live
/deep:deep-workflow "Trauma Surgeon" --depth comprehensive
/deep:deep-workflow --resume software-architect
```

Arguments:
- Required: the subject as free text — a profession or a topic, unless
  `--resume` is given. Invoked bare, with neither, do not guess: run Step 1's
  resume check, and if it turns up nothing, ask what to research and continue
  from Step 2 with the answer
- `--live` — augment with live web search. `WebSearch` is a deferred tool —
  load its schema via `ToolSearch` (`ToolSearch({query: "select:WebSearch"})`)
  before the first call. The invoked research skills carry the same note
- `--depth standard|comprehensive`
- `--resume <slug>` — continue an in-progress run

`--resume` is mutually exclusive with a subject **and** with `--depth` and
`--live`. A resumed run takes its subject, classification, goal, depth, and live
setting from the manifest. One run has one depth: honoring a flag mid-run would
research the first artifacts at one depth and the rest at another while the
manifest recorded only one of them.

```
ERROR: --resume takes its subject from the manifest. Drop the subject argument.
```

```
ERROR: --resume takes its depth and live setting from the manifest.
Drop --depth / --live.
```
Stop, in either case, before writing anything.

## Step 0 — Load Config

```bash
DC="${CLAUDE_PLUGIN_ROOT}/scripts/deep-config.sh"
DA="${CLAUDE_PLUGIN_ROOT}/scripts/deep-artifact.sh"
DW="${CLAUDE_PLUGIN_ROOT}/scripts/deep-workflow.sh"
OUTPUT_DIR=$(bash "$DC" output-dir)
```

**For a fresh run only**, resolve depth and live:

```bash
DEPTH=$(bash "$DC" resolve-depth "$DEPTH_FLAG")
LIVE=$(bash "$DC" resolve-live "$LIVE_FLAG")
```

Pass an empty string for a flag the user did not give. `resolve-depth` exits 2 on
anything but `standard` or `comprehensive`.

**Under `--resume`, do not resolve either one** — the manifest already holds
them, and the flags are rejected above. Step 1 reads them off the run.

Every `deep-workflow.sh` subcommand exits 2 if `jq` is missing. On exit 2 from
Step 0 or Step 1, report the message and stop — nothing has been written yet.

## Step 1 — Resume Check

```bash
bash "$DW" list
```

One tab-separated line per in-progress run: slug, subject, done/total.

**With `--resume <slug>`:** the slug *is* `RUN_ID` — Step 5 is the only other
place it gets assigned, and a resumed run never reaches Step 5. Then
`bash "$DW" read "$RUN_ID"`. On exit 1 there is no such
run. There is also no subject to offer — `--resume` and a subject are mutually
exclusive, and a slug does not reliably invert into the subject that produced
it. So list what does exist and ask for a subject rather than guessing one:

```
No run found for "<slug>".

Runs in progress:
  <slug>  —  <subject>  (<done>/<total> artifacts)

○  Resume one of those instead
○  Start a fresh run — tell me the subject
○  Cancel
```

"Resume one of those instead" asks which slug, then enters the `--resume` path
for it, exactly as the option below does.

If `list` printed nothing, drop the middle block and the first option.

On success, take `DEPTH` and `LIVE` from the manifest:

```bash
RUN_JSON=$(bash "$DW" read "$RUN_ID")
DEPTH=$(printf '%s' "$RUN_JSON" | jq -r '.depth')
LIVE=$(printf '%s' "$RUN_JSON" | jq -r '.live')
```

`RUN_JSON` holds the manifest's *contents*. Step 8's `MANIFEST` holds its
*path* — two different things, so they get two different names.

Print the run's subject, goal, depth, live setting, and artifact list, then **go
straight to Step 6.** Stages 2 through 5 are already recorded in the manifest;
re-asking them would either duplicate the questions or contradict the run.

**Without `--resume`, if `list` printed any runs**, show them and ask:

```
You have research runs in progress:

  <slug>  —  <subject>  (<done>/<total> artifacts)

○  Resume <slug>
○  Start a new run on "<subject>"     — or, with no subject argument,
                                        "Start a new run — tell me the subject"
○  Cancel
```

**"Resume <slug>" enters the `--resume` path, in full.** Set `RUN_ID` to that
slug, read the manifest, take `DEPTH` and `LIVE` from it, and go to Step 6 —
exactly as if `--resume <slug>` had been passed. Step 0 resolved depth and live
for what it assumed was a fresh run, and those values do not apply to a run that
already recorded its own. If the user passed `--depth` or `--live` on this
invocation, say so and drop them:

```
This run was created at <manifest depth> depth, live search <on|off>.
Resuming keeps those; --depth / --live apply only to a new run.
```

One run has one depth. Honoring the flag here would research the remaining
artifacts at a different depth from the ones already done, while the manifest
recorded only one of them.

If `list` printed nothing, continue to Step 2.

## Step 2 — Classify the Subject

Decide whether the subject is a **profession** (a role a person holds — Software
Architect, Trauma Surgeon, Venture Capitalist) or a **topic** (a subject matter —
consensus algorithms, database indexing, agent frameworks). A profession gets a
full profile: persona, blueprint, and checklists. A topic gets a research report.

Show the call and confirm it. Never silently route:

```
"<subject>" looks like a <profession|topic>, so the primary artifact would be a
<profession profile|research report>.

○  That's right
○  No — treat it as a <topic|profession>
○  Cancel
```

The user's answer wins. Record it as the run's `kind`.

## Step 3 — Ask the End Goal

Ask before any research, so the plan serves the component being built:

```
What should this research produce?

○  Agent — an agent definition grounded in this research
○  Skill — a SKILL.md that applies it
○  Reference — a reference document
○  Not sure yet — research first, decide at the end
```

Then ask where it should land. Offer `Plugin` **only** when
`.claude-plugin/marketplace.json` exists at the project root:

```
Where should the component go?

○  Plugin — plugins/<name>/ (one option per discovered plugin)
○  This project — .claude/ (committed; your team gets it)
○  Just me — ~/.claude/ (personal, available in every project)
○  Another directory — I'll give you a path
○  Display only — don't write anything
○  Decide later
```

"Decide later" and "Not sure yet" both record `null`, and `deep-generate` asks at
Stage 8. Everything else is recorded and passed through, so the user is not asked
twice — but only if it is recorded in the shape `deep-artifact.sh component-path`
accepts. There are exactly five `kind` values, and `name` means something
different in each:

| Option shown | `kind` | `name` |
|---|---|---|
| Plugin | `plugin` | the plugin's directory name, e.g. `deep` |
| This project | `project` | `null` |
| Just me | `user` | `null` |
| Another directory | `path` | **the directory itself**, absolute or repo-relative |
| Display only | `none` | `null` |
| Decide later | `null` | `null` |

Record nothing else. A `kind` of `directory`, or a path stored under a key named
`path` or `dir`, makes `component-path` exit 2 at Stage 8 — after every research
pass has run — and the user gets asked the destination question a second time.

## Step 4 — Propose the Research Plan

The primary artifact follows from Step 2: a profession gets a profile, a topic
gets a report. Supporting artifacts are always reports.

**Propose at most three supporting reports**, derived from the subject *and* the
goal type — an agent needs different supporting depth than a reference document.
This proposal is the point of the skill; a user who already knew the right five
supporting topics would not need an orchestrator.

Say the count out loud, because every supporting report is a full research pass
and two more gates:

```
Research plan for "<subject>" (<depth> depth, live search <on|off>):

  1. <subject> — <profession profile|research report>   [primary]
  2. <supporting topic> — research report               [supporting]
  3. <supporting topic> — research report               [supporting]

That's N artifacts. Each one gets a gate before and after.

○  Approve the plan
○  Edit it — add, remove, or reword artifacts
○  Just the primary artifact
○  Cancel
```

Three is a proposal ceiling, not a limit: on "Edit it" the user may add as many
as they want. Loop on "Edit it" until they approve.

## Step 5 — Write the Manifest

Derive the run id from the primary subject and build the manifest:

```bash
RUN_ID=$(bash "$DA" slug "<subject>")
bash "$DW" init "$RUN_ID" "$MANIFEST_JSON"
```

`MANIFEST_JSON` has this shape. `artifacts[].id` values are assigned here, in
order, starting at `a1`; `path` is `null` until an artifact is done:

```json
{
  "run_id": "software-architect",
  "subject": "Software Architect",
  "kind": "profession",
  "goal": {
    "type": "agent",
    "destination": { "kind": "plugin", "name": "deep" }
  },
  "depth": "standard",
  "live": false,
  "status": "in_progress",
  "created_at": "<now>",
  "updated_at": "<now>",
  "artifacts": [
    {
      "id": "a1",
      "kind": "profession",
      "subject": "Software Architect",
      "slug": "software-architect",
      "status": "pending",
      "path": null,
      "note": "primary"
    },
    {
      "id": "a2",
      "kind": "report",
      "subject": "event-driven architecture tradeoffs",
      "slug": "event-driven-architecture-tradeoffs",
      "status": "pending",
      "path": null,
      "note": "supporting"
    }
  ]
}
```

Timestamps are `date -u +%Y-%m-%dT%H:%M:%SZ`. Slugs come from
`bash "$DA" slug "<subject>"` — never hand-written. There is no `component`
field yet; Stage 9 adds it if a component gets generated.

**On exit 3**, a run is already in flight on this slug. Do not overwrite it —
and do **not** fall through to Step 1's generic prompt, whose "Start a new run"
option would come straight back here and exit 3 again, forever. `init` archives
only a `complete` predecessor; an `in_progress` one has no force path, by
design. Offer the three things that actually resolve it:

Read the counts off the manifest first — `bash "$DW" read "$RUN_ID"` — since at
this point only `RUN_ID` is assigned:

```
A run is already in progress for "<subject>" (<done>/<total> artifacts).

○  Resume it — pick up where it left off
○  Discard it and start over — I'll move the manifest aside first
○  Cancel
```

- **Resume it** — enter the `--resume` path for that slug, as Step 1 describes.
- **Discard it and start over** — print the exact command and let the user run
  it, then retry `init`:

  ```
  mv <manifest path> <manifest path>.abandoned
  ```

  Get `<manifest path>` from `bash "$DW" path "$RUN_ID"`. Do not move it
  yourself: it is the only record of work the user may still want.

On exit 2, report the message and stop.

## Step 6 — The Research Loop

One artifact per pass. This loop is **not** a shell loop — every pass contains
user gates and a `Skill` invocation, neither of which can happen inside a
subshell. Each pass is a fresh turn of the conversation.

Start each pass by asking for the next artifact — capture it once, in one
invocation, and read the fields out of the variable:

```bash
ARTIFACT=$(bash "$DW" next "$RUN_ID"); RC=$?
ID=$(printf '%s' "$ARTIFACT" | jq -r '.id')
KIND=$(printf '%s' "$ARTIFACT" | jq -r '.kind')
SUBJECT=$(printf '%s' "$ARTIFACT" | jq -r '.subject')
SLUG=$(printf '%s' "$ARTIFACT" | jq -r '.slug')
```

**`RC` of 1 means the plan is exhausted — go to Step 7.** Do not run `next`
twice, once to test and once to read, and do not paste its JSON back into a
quoted assignment: a subject containing an apostrophe — "Children's Book
Illustrator" — would break the quoting.

### 6.1 Pre-gate

Check for an existing artifact first — this skill owns the cache decision, which
is why the sub-skills run with `--in-workflow`.

A hit is **not** simply `check` exiting 0. `check` reports that the JSON exists
and parses. For a report that is the same as complete, because `deep-research`
writes it in one pass. For a profile it is not: `deep-persona` invoked standalone
leaves a valid profile carrying only a `persona` block. Recording that as done
would generate a component from a profile with no blueprint and no checklists,
with no error anywhere. So:

```bash
if [ "$KIND" = "profession" ]; then
  TARGET=$(bash "$DA" path profile "$SLUG")
  if GENERATED_AT=$(bash "$DA" check "$TARGET") \
     && jq -e 'has("persona") and has("blueprint") and has("checklists")' \
          "$TARGET" >/dev/null 2>&1; then
    HIT=yes
  else
    HIT=no
  fi
else
  TARGET=$(bash "$DA" path report "$SLUG")
  if GENERATED_AT=$(bash "$DA" check "$TARGET"); then HIT=yes; else HIT=no; fi
fi
```

Keep `check`'s output: it prints the artifact's `generated_at`, which the hit
prompt below needs. Do not `stat` the file and never guess the date.

`check` prints the raw field — `2026-09-04T13:22:01Z`, or the literal `unknown`
when the key is absent. Show just the date part in the prompt, to match every
other prompt in the plugin, and show `unknown` as-is.

A profile missing any of the three blocks is a miss. The sub-skill then runs and
regenerates **every** block, so a partial profile comes back complete. It does
not selectively fill the gaps: `deep-profession`'s Step 4 writes the base
profile with `write`, which replaces the whole file, and its Step 5 then
regenerates persona, blueprint, and checklists unconditionally. That is safe
here — the artifact ends complete either way — and it is why `deep-profession`
under `--in-workflow` must never short-circuit on its own cache check. The cache
decision is made here, once.

On a miss:

```
Next up (<n> of <total>): <subject>  —  <profession profile|research report>

○  Research it
○  Skip it
○  Edit its scope — reword the subject
○  Stop the run
```

On a hit, replace "Research it" with two options:

```
Next up (<n> of <total>): <subject>  —  <profession profile|research report>
An artifact already exists (generated <GENERATED_AT>).

○  Use the existing artifact
○  Regenerate it
○  Skip it
○  Edit its scope — reword the subject
○  Stop the run
```

- **Use the existing artifact** — `bash "$DW" mark "$RUN_ID" "$ID" done "$TARGET"`,
  then go to 6.4. Invoke nothing.
- **Regenerate it** — continue to 6.2 with `--refresh`.
- **Research it** — continue to 6.2 without `--refresh`.
- **Skip it** — `bash "$DW" mark "$RUN_ID" "$ID" skipped "" "skipped by request"`,
  then continue the loop.
- **Edit its scope** — ask for the new wording, re-derive the slug with
  `bash "$DA" slug`, `mark` the old artifact `skipped` with the reason, `add` the
  reworded one, and re-enter the loop. `add` appends, so say where it landed:

  ```
  Reworded. It'll run last, after the other <n> artifacts.
  ```

  The reworded artifact does **not** take the old one's slot. Append-only keeps
  ids monotonic and keeps the manifest an append-log of what the run decided, in
  the order it decided — but a user who just reworded the artifact in front of
  them will otherwise expect it to run next.
- **Stop the run** — go to the stop path at the end of this section.

### 6.2 Invoke

Use the `Skill` tool. For `kind: profession`:

```
deep:deep-profession "<subject>" --depth <depth> [--live] --in-workflow [--refresh]
```

For `kind: report`:

```
deep:deep-research "<subject>" --depth <depth> [--live] --in-workflow [--refresh]
```

Pass `--live` only when `LIVE` is `true`. Pass `--refresh` only when the pre-gate
said regenerate. Then follow the sub-skill's steps through to its terminal
summary.

### 6.3 Record

The sub-skill's last line is `ARTIFACT: <path>`. Record it:

```bash
bash "$DW" mark "$RUN_ID" "$ID" done "<the path from the ARTIFACT: line>"
```

`mark` normalizes the path to repo-relative. If the sub-skill printed no
`ARTIFACT:` line, it produced nothing usable:

```bash
bash "$DW" mark "$RUN_ID" "$ID" skipped "" "no artifact produced"
```

Say so at the review gate and continue the loop.

If `mark` exits 2, the id is not in the manifest and the run state is
inconsistent. Report it and stop **without further writes** — do not guess an id.

### 6.4 Re-anchor

```bash
bash "$DW" read "$RUN_ID"
```

Re-read the manifest before deciding anything else. This is not ceremony: a
six-step sub-skill just ran, and the manifest is the only reliable record of what
this run is, what remains, and what the goal was.

### 6.5 Review gate

```
<subject> — done.
  Saved to: <path>
  <one-line summary of what the artifact contains>

Progress: <done>/<total> artifacts

○  Continue
○  Regenerate this artifact
○  Add a follow-up topic
○  Stop the run
```

- **Continue** — loop.
- **Regenerate this artifact** — go back to 6.2 with `--refresh`, then 6.3 and
  6.4, then return to this gate. Do **not** set the artifact back to `pending`
  and do not go through `next`: this gate already holds the id, kind, and
  subject, and re-entering through the pre-gate would find the artifact just
  written in cache and ask the cache question the user just answered.
- **Add a follow-up topic** — ask for it, then:

  ```bash
  NEW_ID=$(bash "$DW" add "$RUN_ID" "$FOLLOWUP_JSON")
  ```

  where `FOLLOWUP_JSON` — named apart from this step's `ARTIFACT`, which holds
  the artifact currently being worked — is
  `{"kind":"report","subject":"...","slug":"...","status":"pending","path":null,"note":"supporting"}`
  with the slug from `bash "$DA" slug`. `add` assigns and prints the id. Then
  loop — `next` will reach it. This is the only way the plan grows after Step 4.
- **Stop the run** — the stop path, below.

### The stop path

The manifest stays `in_progress`. Print the exact command to come back to:

```
Stopped. <done>/<total> artifacts complete.
Resume with: /deep:deep-workflow --resume <run_id>
```

Stop.

## Step 7 — Synthesis

The loop ended because `next` exited 1: nothing is pending.

```bash
bash "$DW" paths "$RUN_ID"
```

One absolute path per `done` artifact.

```
Research complete for "<subject>".

  <n> artifacts done, <m> skipped

  <path>
  <path>

○  Continue to generating a component
○  Add another topic
○  Stop here
```

"Add another topic" calls `add` exactly as 6.5 does and re-enters Step 6.

"Stop here" takes the stop path from Step 6: the manifest stays `in_progress`
and the exact `--resume` command gets printed. It does **not** fall through to
Step 9 — the user declined to finish, and a run marked `complete` would drop out
of `list`. A resumed run with nothing pending lands straight back at this gate.

## Step 8 — Offer Generation

Skip this step entirely if no artifact is `done` — there is nothing to ground a
component in. Go to Step 9 and say so.

```
Ready to build the <agent|skill|reference|component> from this research?

  Grounded in <n> artifacts: <primary subject> plus <n-1> supporting reports.

○  Generate it
○  Not now — I'll run deep:deep-generate later
```

On "Generate it", get the manifest path from the script first — `output_dir` may
be configured relative or absolute, so never assemble it by hand:

```bash
MANIFEST=$(bash "$DW" path "$RUN_ID")
```

Then invoke `deep:deep-generate` through the `Skill` tool:

```
deep:deep-generate --from-manifest <the path MANIFEST holds>
```

`deep-generate` reads the
run's `goal.type` and `goal.destination` and skips the questions Step 3 already
answered — but its own show-and-confirm gate still runs. This skill does not
bypass it.

Its last line is `COMPONENT: <path>`, or `COMPONENT: none` when nothing was
written. Keep it for Step 9 — like `ARTIFACT:`, it exists because `Skill`
returns no value. Re-read the manifest before doing anything with it.

On "Not now", print the command so it can be run later.

## Step 9 — Complete

Mark the run complete **only if at least one artifact is `done`**:

```bash
bash "$DW" complete "$RUN_ID" "<the path from the COMPONENT: line>"
```

Pass the path only when `deep-generate` reported one. `COMPONENT: none`, no
`COMPONENT:` line at all, and "Not now" are all the same case: run
`bash "$DW" complete "$RUN_ID"` with no second argument and leave `component`
unset.

A run that reached the end with nothing researched stays `in_progress`, so
`list` still offers it and `--resume` still works.

```
Run complete: <subject>
  Classification: <profession|topic>
  Depth: <depth>  |  Live search: <yes|no>
  Artifacts: <n> done, <m> skipped
  Component: <path written|not generated>
  Manifest: <the path `bash "$DW" path "$RUN_ID"` printed>
```

Read `Component:` off the manifest you just wrote — `jq -r '.component // "not
generated"'` — not off recall. `deep-generate` is a long sub-skill and this
summary is printed after it.

The manifest is kept — it is the run's audit record. Starting a fresh run on the
same subject archives it rather than deleting it. `.deep-workflow/` is a
reasonable `.gitignore` entry for anyone who does not want run state committed.

## Error Handling

| Situation | What to do |
|---|---|
| `jq` missing (any script exits 2 with that message) | report it and stop; nothing has been written |
| `init` exits 3 | a run is in flight on that slug — offer Step 5's three options: resume it, set the manifest aside with the printed `mv`, or cancel. Never Step 1's generic prompt, whose "start a new run" returns here |
| `--resume` with no manifest (`read` exits 1) | report it, list the runs that do exist, ask for a subject — a slug does not invert |
| `--resume` with `--depth` or `--live` | report the conflict and stop; the manifest owns both |
| Sub-skill produced no `ARTIFACT:` line | `mark` it `skipped` with the reason, surface it at 6.5, continue |
| `mark` exits 2 | the manifest is inconsistent — report and stop without further writes |
| Step 8 with zero `done` artifacts | skip the generate offer, print the summary, leave the run `in_progress` |
| User stops mid-run | manifest stays `in_progress`; print the exact `--resume` command |
| `component-path` exits 2 inside `deep-generate` | that skill re-asks its destination; the run is unaffected |
| `deep-generate` printed no `COMPONENT:` line | `complete` the run with no component; the summary says "not generated" |
`````

- [ ] **Step 2: Verify the skill validates**

```bash
bash plugins/deep/tests/validate.sh
```

Expected: a new `OK  deep-workflow/SKILL.md` line (frontmatter carries `name:`, `description:`, and `version:`) and `All checks passed.` The `EXPECTED_SKILLS` array does not know about it yet — Task 8.

- [ ] **Step 3: Check the skill's own cross-references resolve**

Every script path, subcommand, and flag the skill names must exist:

```bash
f=plugins/deep/skills/deep-workflow/SKILL.md
for sub in path init read list add mark next paths complete; do
  # -F is required, not stylistic: BSD grep treats a `$` mid-pattern as an
  # anchor, so the BRE `"$DW" path` can never match and every subcommand
  # reports MISSING even when all of them are present.
  grep -qF "\"\$DW\" $sub" "$f" || echo "MISSING in skill: $sub"
done
grep -q 'component-path' plugins/deep/scripts/deep-artifact.sh || echo "MISSING: component-path"
grep -q -- '--in-workflow' plugins/deep/skills/deep-profession/SKILL.md || echo "MISSING: profession --in-workflow"
grep -q -- '--in-workflow' plugins/deep/skills/deep-research/SKILL.md || echo "MISSING: research --in-workflow"
grep -q -- '--from-manifest' plugins/deep/skills/deep-generate/SKILL.md || echo "MISSING: generate --from-manifest"
echo "cross-reference check done"
```

Expected: no `MISSING` lines.

- [ ] **Step 4: Commit**

```bash
git add plugins/deep/skills/deep-workflow/SKILL.md
git commit -m "feat(deep): add the deep-workflow research orchestrator

One entry point: classify the subject, ask what the research is for, plan
the artifacts, then research them behind a gate on either side, and offer
to generate one component grounded in all of them.

Sub-skills are invoked through the Skill tool with --in-workflow rather
than restated in prose (ADR 0003). Because Skill returns no value, the
artifact path arrives on an ARTIFACT: line and the loop re-reads the
manifest after every sub-skill instead of trusting recall."
```

---

## Task 8: wiring, docs, and versions

**Files:**
- Modify: `plugins/deep/tests/validate.sh:78` and `:98`
- Modify: `plugins/deep/references/helper-scripts.md`
- Modify: `plugins/deep/README.md`
- Modify: `plugins/deep/.claude-plugin/plugin.json`
- Modify: `.claude-plugin/marketplace.json`
- Modify: `CLAUDE.md`

**Interfaces:**
- Consumes: everything from Tasks 1–7.
- Produces: nothing new. This task makes CI enforce what the earlier tasks built, and documents it.

- [ ] **Step 1: Teach `validate.sh` about the new skill and script**

`plugins/deep/tests/validate.sh` hard-codes what must exist. Two lines change:

```bash
EXPECTED_SKILLS=(deep-research deep-persona deep-blueprint deep-checklist deep-profession deep-generate deep-workflow)
```

```bash
EXPECTED_SCRIPTS=(deep-config.sh deep-artifact.sh deep-workflow.sh)
```

Also update the comment above `EXPECTED_SKILLS` — it says `# Verify all 6 skills exist`, and there are now seven.

- [ ] **Step 2: Run it and watch it fail for the right reason**

```bash
chmod +x plugins/deep/scripts/deep-workflow.sh
bash plugins/deep/tests/validate.sh
```

Expected: `All checks passed.` If `scripts/deep-workflow.sh — missing or not executable` appears, the `chmod +x` above is the fix — `validate.sh` tests for the executable bit, not just existence.

- [ ] **Step 3: Document both scripts in `references/helper-scripts.md`**

Change the opening line — "Two scripts hold the config and artifact logic every skill needs" — to "Three scripts hold the config, artifact, and run-state logic every skill needs."

Add to the `deep-artifact.sh` section, after the `path` kinds table:

````markdown
`component-path` is the same idea for a *generated component* rather than a
research artifact:

```bash
bash "$DA" component-path plugin agent software-architect deep
bash "$DA" component-path project skill software-architect
bash "$DA" component-path user reference software-architect
bash "$DA" component-path path agent software-architect docs/research
```

| kind | base | agent | skill | reference |
| --- | --- | --- | --- | --- |
| `plugin` | `plugins/<name>/` | `agents/<slug>.md` | `skills/<slug>/SKILL.md` | `references/<slug>.md` |
| `project` | `.claude/` | `agents/<slug>.md` | `skills/<slug>/SKILL.md` | `references/<slug>.md` |
| `user` | `~/.claude/` | `agents/<slug>.md` | `skills/<slug>/SKILL.md` | `references/<slug>.md` |
| `path` | the given directory | `<slug>.md` | `<slug>/SKILL.md` | `<slug>.md` |
| `none` | — | exit 2 | exit 2 | exit 2 |

Paths are absolute. `kind: none` is `deep-generate`'s "display only" option and
has no path by definition, so asking for one is a usage error. A `reference`
document is inert wherever it lands — nothing loads a `references/` directory
automatically; a skill or agent has to point at it.
````

Then add a new top-level section:

````markdown
## `deep-workflow.sh` — run manifests

```bash
bash "$DW" path software-architect
bash "$DW" init software-architect "$MANIFEST_JSON"
bash "$DW" read software-architect
bash "$DW" list
bash "$DW" add software-architect "$ARTIFACT_JSON"
bash "$DW" mark software-architect a1 done "$PROFILE"
bash "$DW" next software-architect
bash "$DW" done software-architect
bash "$DW" paths software-architect
bash "$DW" complete software-architect
bash "$DW" complete software-architect "$COMPONENT_PATH"
```

One manifest per run, at `<output_dir>/.deep-workflow/<slug>.json`. It records
the run's subject, classification, goal, resolved settings, and every planned
research artifact with a status.

- **`init`** — writes a new run. Exits **3** when that slug's run is still
  `in_progress`; that is the one case where overwriting loses work, and it is
  what makes resume explicit. A `complete` predecessor is archived to
  `<slug>.<created_at>.json` (punctuation stripped) and `init` returns 0, so
  `<slug>.json` is always the current run and history is kept.
- **`add`** — appends an artifact, assigns the next `aN` id, and prints it.
  Validates the shape: `kind` must be `profession` or `report`, `subject` and
  `slug` must be non-empty, and `status` — which defaults to `pending`, as
  `path` defaults to `null` — must be a known one. `init` applies the same rules
  to every entry in `artifacts[]`, before it archives anything. A manifest is
  hand-editable, and an artifact with no slug reaches the workflow's pre-gate as
  a request to research nothing.
- **`mark`** — sets an artifact's status, path, and note. Exits 2 on an unknown
  id rather than silently doing nothing. Paths are normalized to repo-relative:
  both producers print absolute paths, and a manifest is a committable file.
- **`next`** — the research loop's iterator: the first `pending` artifact as
  JSON, exit **1** when none are left.
- **`done`** — every `done` artifact as a JSON array, with each `path`
  absolutized against the project root. The manifest stores paths
  repo-relative so it stays committable; consumers need to open the file, so
  the conversion lives in one place. `deep-generate --from-manifest` reads the
  run through this, never by filtering `.artifacts` itself.
- **`paths`** — derived from `done`: the absolute path of every `done`
  artifact, one per line.
- **`list`** — one line per `in_progress` run, `<slug>\t<subject>\t<done>/<total>`.
  Archives never appear.
- **`complete`** — sets the run `status`. Given a second argument, records it as
  the run's `component`, relativized: that is the path `deep-generate` reported
  on its `COMPONENT:` line, and recording it is what makes the kept manifest a
  full record of the run rather than just its research.

| Code | Meaning |
| --- | --- |
| 0 | success |
| 1 | manifest not found, or `next` found no pending artifact |
| 2 | bad arguments, invalid JSON, unknown subcommand |
| 3 | `init` against a run that is still `in_progress` |

Every write is atomic (`mktemp` + `mv`). Requires `jq`.
````

- [ ] **Step 4: Update `plugins/deep/README.md`**

Four edits:

1. Add a row to the skills table, first — it is the entry point:

````markdown
| `deep:deep-workflow` | Guided end-to-end run: classify, plan, research, generate |
````

2. Add to Quick Start, above the existing examples:

````bash
# Guided end-to-end: research a subject and build a component from it
/deep:deep-workflow "Software Architect"

# Resume a run you stopped
/deep:deep-workflow --resume software-architect
````

3. In Helper Scripts, change "Two scripts under `scripts/` own that logic" to
   "Three scripts under `scripts/` own that logic", extend the `deep-artifact.sh`
   bullet with `component-path`, and add:

````markdown
- **`deep-workflow.sh`** — owns run state for `deep:deep-workflow`: one manifest
  per run recording the plan, the goal, and each artifact's status. `init` exits
  3 rather than overwrite a run in progress, and archives a completed one.
  Manifest paths are stored repo-relative and handed back absolute by `done`
  and `paths`, so the file stays committable and its consumers stay portable.
````

4. Extend Output Layout and add the gitignore note:

````markdown
```
research/
  .deep-workflow/
    software-architect.json
    software-architect.20260814T090000Z.json   # archived earlier run
  software-architect.json
  software-architect-persona.md
  software-architect-blueprint.md
  software-architect-checklists.md
  research/
    distributed-systems-consensus.json
    distributed-systems-consensus.md
```

`.deep-workflow/` holds run state, not research. It is a reasonable
`.gitignore` entry if you would rather not commit it; the research artifacts
themselves are unaffected either way.
````

- [ ] **Step 5: Retarget `deep-generate`'s Next-steps block**

`plugins/deep/skills/deep-generate/SKILL.md`, Step 6's terminal summary. The
three `Next steps:` lines still assume every component lands in a plugin, which
Task 6's destination prompt made false — a component can land in a project's
`.claude/agents/`, `.claude/skills/`, or an arbitrary path. Replace the fenced
block's `Next steps:` lines with wording that branches on the destination the
run actually chose.

Replace these three lines:

```
- Agent: The agent is now available in <plugin-name>. Invoke it with @<slug>-expert in Claude Code.
- Skill: The skill is now available as <plugin-name>:<slug>-advisor. Invoke it with /<plugin-name>:<slug>-advisor.
- Reference: Reference this file in any skill or agent via $CLAUDE_PLUGIN_ROOT/references/<filename>.md.
```

with these:

```
- Agent, in a plugin: invoke it with @<slug>-expert once the plugin is installed.
- Agent, in .claude/agents/: invoke it with @<slug>-expert in this project.
- Skill, in a plugin: invoke it with /<plugin-name>:<slug>-advisor.
- Skill, in .claude/skills/: invoke it with /<slug>-advisor in this project.
- Reference, in a plugin: cite it as $CLAUDE_PLUGIN_ROOT/references/<filename>.md.
- Reference, elsewhere: cite it by its path relative to the project root.
```

Print only the lines that match the destination this run wrote to. A run that
chose an arbitrary path prints the file path and nothing else.

Verify:

```bash
grep -c 'CLAUDE_PLUGIN_ROOT' plugins/deep/skills/deep-generate/SKILL.md
grep -n 'in .claude/agents/' plugins/deep/skills/deep-generate/SKILL.md
```

Expected: `CLAUDE_PLUGIN_ROOT` still appears (it is correct for the plugin
case), and the `.claude/agents/` line is present.

- [ ] **Step 6: Bump the versions**

`plugins/deep/.claude-plugin/plugin.json`: `"version": "0.2.0"` → `"0.3.0"`.

`.claude-plugin/marketplace.json`: the `deep` entry's `version` → `"0.3.0"`.
Both must match — `ci/check-version-bumps.sh` enforces it.

```bash
jq -r '.version' plugins/deep/.claude-plugin/plugin.json
jq -r '.plugins[] | select(.name == "deep") | .version' .claude-plugin/marketplace.json
```

Expected: `0.3.0` twice.

- [ ] **Step 7: Update the repo-level `CLAUDE.md`**

In the `## deep plugin` section, replace the helper-scripts paragraph's final
sentence and add the new facts. The section should end up saying:

````markdown
**Helper scripts**: `scripts/deep-config.sh` resolves settings (including the
flag > config > default precedence for `--depth` and `--live`);
`scripts/deep-artifact.sh` owns slug derivation, artifact paths, and every
profile write — plus `component-path`, which resolves where a *generated
component* lands (marketplace plugin, project `.claude/`, user `~/.claude/`, or
a named directory). Never hand-write a component path in a skill.
`scripts/deep-workflow.sh` owns run state for `deep:deep-workflow`: one manifest
per run at `<output_dir>/.deep-workflow/<slug>.json`. `put-block` replaces one
section of a profile and preserves the rest, which is what keeps `deep:persona`
from clobbering `deep:blueprint`'s output. Skills call these rather than reading
`deep.json` or hand-merging JSON — see
`plugins/deep/references/helper-scripts.md`. All three require `jq`.

**`deep-workflow` invokes, it does not inline**: it is the only skill in this
plugin carrying `Skill` in `allowed-tools`, and it deliberately breaks
`deep-profession`'s inline-by-reference precedent. `Skill` returns no value, so
the artifact path arrives on an `ARTIFACT:` line printed by the sub-skill under
`--in-workflow`, `deep-generate` reports what it wrote on a `COMPONENT:` line,
and the workflow re-reads its manifest after every sub-skill rather than relying
on recall. See
`docs/adr/0003-deep-workflow-invokes-sub-skills.md`.
````

- [ ] **Step 8: Run the whole CI suite**

```bash
bash ci/validate-plugins.sh
bash plugins/deep/tests/validate.sh
bash plugins/deep/scripts/tests/deep-workflow-test.sh
bash plugins/deep/scripts/tests/deep-artifact-test.sh
bash plugins/deep/scripts/tests/deep-config-test.sh
bash ci/check-version-bumps.sh
```

Expected: all pass. `ci/validate-plugins.sh` picks up the new test file on its
own through the `*/scripts/tests/*-test.sh` glob — no CI wiring needed.

Two notes on `check-version-bumps.sh`. Locally, with no `GITHUB_BASE_REF`, it
falls back to `HEAD~1..HEAD` — so run it **after** this task's commit, the one
carrying the bump, and it should print `[deep] version bumped 0.2.0 → 0.3.0`.
Run after any earlier task's commit it instead says `files changed but version
is still 0.2.0 — bump required`; locally that is a **warning** (`STRICT_MODE`
defaults to `false`). Do not bump in Tasks 1–7 to silence it: in CI the script
diffs against the **merge base**, not `HEAD~1`, so the single bump here covers
every commit on the branch. One bump per feature is the convention.

- [ ] **Step 9: Commit**

```bash
git add plugins/deep/tests/validate.sh plugins/deep/references/helper-scripts.md \
        plugins/deep/README.md plugins/deep/skills/deep-generate/SKILL.md \
        plugins/deep/.claude-plugin/plugin.json \
        .claude-plugin/marketplace.json CLAUDE.md
git commit -m "docs(deep): document deep-workflow; bump to 0.3.0

validate.sh now expects the seventh skill and the third script, so CI
fails if either goes missing. helper-scripts.md carries the full
deep-workflow.sh contract and component-path's destination table.
deep-generate's Next-steps block no longer assumes a plugin destination."
```

---

## Verification

After Task 8, the whole feature is checkable from a clean tree:

```bash
bash ci/validate-plugins.sh && bash plugins/deep/tests/validate.sh
```

The parts that no script can check — that the stage gates read well, that the
sub-skill invocations actually fire, that a generated component reads as though
it knew the supporting research — need one real run:

```bash
/deep:deep-workflow "Software Architect"
```

Take it through a profession primary plus one supporting report, stop at the
review gate, resume with `--resume software-architect`, and generate at the end.
That exercises the pre-gate, the review gate, the re-anchor, `add`, the stop
path, resume-into-Stage-6, and `--from-manifest` in one pass.
