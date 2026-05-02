# Docs Audit Plugin Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers-extended-cc:subagent-driven-development (recommended) or superpowers-extended-cc:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Implement the `docs-audit` plugin per the spec at `docs/specs/2026-05-01-docs-audit-design.md` — a ralph-loop convergence audit that flags doc drift in operational files and auto-fixes human-facing supporting docs, emitting a single GitHub issue per run.

**Architecture:** A new plugin under `plugins/docs-audit/` with a single skill that loads config, detects ralph-loop availability, and dispatches an iteration loop that runs five parallel detection sub-agents per iteration. Deterministic logic (config merge, denylist matching, state management, GitHub fallback) lives in bash scripts under `plugins/docs-audit/scripts/`. The audit prompt body in `references/audit-prompt.md` is mode-agnostic — same content works as a ralph-loop re-fed prompt or as inline-mode instructions.

**Tech Stack:** Bash (scripts), `jq` (JSON manipulation), `gh` CLI (GitHub fallback), GitHub MCP server (`mcp__github__*` tools, preferred), markdown (skill + reference docs).

---

## File Structure

```
plugins/docs-audit/
  .claude-plugin/
    plugin.json                       # Manifest
  skills/
    docs-audit/
      SKILL.md                        # Entry point — config, mode detect, dispatch
  references/
    audit-prompt.md                   # Iteration body (mode-agnostic)
    operational-paths.md              # Read-only path patterns
    finding-schema.md                 # JSON shape of structured findings
    detection-categories.md           # What each sub-agent scans
  scripts/
    load-config.sh                    # Merge .docs-audit.json + .local.json → JSON to stdout
    match-denylist.sh                 # Exit 0 if path matches operational denylist, 1 otherwise
    iterate.sh                        # State machine: start | apply-fixes | check-convergence
    ensure-label.sh                   # Idempotent label creation (gh CLI; no MCP equivalent)
    create-issue-fallback.sh          # gh CLI fallback for issue creation
  tests/
    test-load-config.sh
    test-match-denylist.sh
    test-iterate.sh
    test-ensure-label.sh
    test-create-issue-fallback.sh
    fixtures/                         # Test inputs
    run-all.sh                        # Test driver
  docs-audit.example.json             # Shared config template
  docs-audit.local.example.json       # Per-developer config template
  settings.example.md                 # Configuration documentation
  README.md
.claude-plugin/marketplace.json       # MODIFIED — add docs-audit entry
```

---

## Task 1: Plugin Scaffolding

**Goal:** Create the plugin directory skeleton, manifest, and marketplace registration so the plugin is structurally valid (passes existing CI lint) but functionally inert.

**Files:**
- Create: `plugins/docs-audit/.claude-plugin/plugin.json`
- Modify: `.claude-plugin/marketplace.json` (append docs-audit entry)
- Create: `plugins/docs-audit/scripts/.keep`
- Create: `plugins/docs-audit/references/.keep`
- Create: `plugins/docs-audit/skills/docs-audit/.keep`
- Create: `plugins/docs-audit/tests/.keep`

**Acceptance Criteria:**
- [ ] `plugins/docs-audit/` exists with the directory structure shown in File Structure
- [ ] `plugin.json` has `name`, `version=0.1.0`, `description`, `author.name`, `author.email`, `keywords`
- [ ] `.claude-plugin/marketplace.json` contains a docs-audit entry with matching version
- [ ] `bash ci/validate-plugins.sh` exits 0

**Verify:** `bash ci/validate-plugins.sh` → "All plugins valid"

**Steps:**

- [ ] **Step 1: Create directory structure**

```bash
mkdir -p plugins/docs-audit/.claude-plugin
mkdir -p plugins/docs-audit/skills/docs-audit
mkdir -p plugins/docs-audit/references
mkdir -p plugins/docs-audit/scripts
mkdir -p plugins/docs-audit/tests/fixtures
touch plugins/docs-audit/skills/docs-audit/.keep
touch plugins/docs-audit/references/.keep
touch plugins/docs-audit/scripts/.keep
touch plugins/docs-audit/tests/.keep
```

- [ ] **Step 2: Write `plugins/docs-audit/.claude-plugin/plugin.json`**

```json
{
  "name": "docs-audit",
  "version": "0.1.0",
  "description": "Ralph-loop convergence audit of plugin marketplace docs — flags drift, coverage gaps, and consistency issues; auto-fixes human-facing supporting docs.",
  "author": {
    "name": "logikone",
    "email": "4296009+logikone@users.noreply.github.com"
  },
  "keywords": ["docs", "audit", "marketplace", "ralph-loop", "ci"]
}
```

- [ ] **Step 3: Add marketplace entry**

Edit `.claude-plugin/marketplace.json` to insert a new entry into the `plugins` array (after the existing `jira-workflow` entry):

```json
    {
      "name": "docs-audit",
      "source": "./plugins/docs-audit",
      "description": "Ralph-loop convergence audit of plugin marketplace docs — flags drift, coverage gaps, and consistency issues; auto-fixes human-facing supporting docs.",
      "version": "0.1.0"
    }
```

- [ ] **Step 4: Verify structural validation**

Run: `bash ci/validate-plugins.sh`
Expected: passes (exit 0). If it fails on missing `hooks/hooks.json`, that's expected — docs-audit has no hooks; the validator should treat hooks/ as optional. If validator errors here, file the gap as a separate fix in plan-hygiene category but do not block this task.

- [ ] **Step 5: Commit**

```bash
git add plugins/docs-audit/ .claude-plugin/marketplace.json
git commit -m "feat(docs-audit): scaffold plugin structure and manifest"
```

---

## Task 2: Reference Documents

**Goal:** Write the three reference markdown files that codify the spec's invariants in a form the audit prompt and helper scripts can both consume.

**Files:**
- Create: `plugins/docs-audit/references/operational-paths.md`
- Create: `plugins/docs-audit/references/finding-schema.md`
- Create: `plugins/docs-audit/references/detection-categories.md`

**Acceptance Criteria:**
- [ ] Each file exists, is non-empty, and is valid markdown
- [ ] `operational-paths.md` lists the seven base operational path patterns from the spec, in machine-readable form
- [ ] `finding-schema.md` shows the JSON shape with field semantics
- [ ] `detection-categories.md` describes all five categories and their scan logic

**Verify:** `grep -c '^- ' plugins/docs-audit/references/operational-paths.md` → ≥7

**Steps:**

- [ ] **Step 1: Write `plugins/docs-audit/references/operational-paths.md`**

```markdown
# Operational Paths — Read-Only

Files matching these glob patterns are loaded by Claude Code at runtime; modifying them changes routing or behavior. The docs-audit auto-fix phase MUST NOT write to any path matching these patterns, regardless of sub-agent classification.

## Base patterns (always applied)

- `**/SKILL.md`
- `**/agents/**/*.md`
- `**/hooks/**`
- `**/references/**`
- `**/.claude-plugin/**`
- `.claude-plugin/**`
- `**/CLAUDE.md`

## Configurable additions

The `extra_operational_paths` field in `.docs-audit.json` adds patterns to this list. A path appearing in both the base patterns and the auto-fix allowlist is treated as operational (read-only wins).

## Matcher contract

`scripts/match-denylist.sh <path>` exits 0 if the path matches any pattern (operational), exits 1 if not (auto-fix eligible). The script reads the base patterns from this file and the configured extras from `.docs-audit.json`.
```

- [ ] **Step 2: Write `plugins/docs-audit/references/finding-schema.md`**

```markdown
# Finding Schema

Each detection sub-agent emits findings as line-delimited JSON (`.jsonl`). One JSON object per line.

## Fields

| Field | Type | Required | Description |
|---|---|---|---|
| `category` | string | yes | One of: `drift`, `coverage`, `consistency`, `style`, `plan_hygiene` |
| `severity` | string | yes | One of: `high`, `medium`, `low` |
| `files` | array of strings | yes | Repo-relative paths the finding concerns; first entry is primary |
| `description` | string | yes | Plain-English description of the issue |
| `recommendation` | string | yes | Specific suggested action; must include alternatives if ambiguous |
| `fix_class` | string | yes | One of: `auto`, `flag-only` |
| `auto_fix` | object | only if `fix_class=auto` | See below |

## `auto_fix` sub-object

| Field | Type | Description |
|---|---|---|
| `operation` | string | One of: `edit`, `append`, `create` |
| `path` | string | Target path (must be the same as `files[0]`) |
| `diff` | string | Unified diff for `edit`, content to append for `append`, full file body for `create` |

## Example findings

Drift, flag-only:

```json
{"category":"drift","severity":"medium","files":["plugins/jira-workflow/README.md"],"description":"README mentions a --dry-run flag at line 42 but jira-create/SKILL.md no longer documents it.","recommendation":"Either restore the flag in the skill or remove the README mention.","fix_class":"flag-only"}
```

Coverage, auto-fixable:

```json
{"category":"coverage","severity":"low","files":["plugins/jira-workflow/README.md"],"description":"Skill jira-routine is not mentioned in the plugin README's skill list.","recommendation":"Append a bullet to the skill list referencing jira-routine.","fix_class":"auto","auto_fix":{"operation":"append","path":"plugins/jira-workflow/README.md","diff":"- jira-routine — schedule recurring Jira agents\n"}}
```
```

- [ ] **Step 3: Write `plugins/docs-audit/references/detection-categories.md`**

```markdown
# Detection Categories

Five sub-agents run in parallel per iteration. Each writes findings to `<category>.jsonl` in the iteration directory.

## A. Drift (`drift-agent`)

Reads each human-facing doc and verifies factual claims against actual code state.

**Inputs:** repo file tree, plugin manifests, skill/agent/hook listings.

**Examples of findings:**
- Plugin README mentions a flag/option that the SKILL.md no longer documents
- Root README claims "5 plugins" but only 2 exist
- CLAUDE.md describes a directory layout that no longer matches reality (operational → flag-only)

LLM-judgment-heavy; the sub-agent receives docs and a structural index, identifies claims, and verifies each.

## B. Coverage (`coverage-agent`)

Enumerates components per plugin and verifies each appears in expected docs.

**Checks:**
- Each `skills/<name>/` directory mentioned in the plugin's `README.md`
- Each agent in `agents/` mentioned in plugin README
- Each hook in `hooks/hooks.json` mentioned in plugin README
- `plugin.json` `keywords` array reflects skill domain

Mostly mechanical with the coverage map enumerated by reading the filesystem.

## C. Cross-file consistency (`consistency-agent`)

Verifies invariants spanning multiple files.

**Checks:**
- `marketplace.json[].version` == `plugins/<name>/.claude-plugin/plugin.json.version`
- `marketplace.json[].description` == `plugin.json.description`
- Skill directory name matches the SKILL.md description's referenced command
- Hook script paths in `hooks.json` resolve to actual files under `hooks/scripts/`

All mechanical.

## D. Style (`style-agent`)

Two-part:

1. If `custom_linter` is configured (path relative to repo root), invoke it. Each linter line maps to one finding (`flag-only`).
2. Generic checks (always run):
   - Broken intra-repo markdown links — auto-fixable if a renamed target is found
   - README section ordering against template
   - Trailing whitespace and mixed line endings — auto-fixable

## E. Plan hygiene (`plan-hygiene-agent`)

Only runs if any path under `plans/` or `plans-workspace/` (or any path from `extra_audit_paths`) is configured. Reads plan files and compares stated status against git/PR reality.

**Checks:**
- Plan claims "in progress" but the corresponding feature branch is merged → flag
- Plan claims "TODO" but `plans-workspace/<name>/iteration-log.md` exists → flag
- Iteration log has stale "next iteration" entries when convergence is documented

Recommendations only; auto-fix paths in `plans/` are eligible for closing-out updates (e.g., adding a "Status: completed YYYY-MM-DD" line) but never deletion.
```

- [ ] **Step 4: Verify**

Run: `wc -l plugins/docs-audit/references/*.md`
Expected: Three files, each non-trivial line count.

Run: `grep -c '^- ' plugins/docs-audit/references/operational-paths.md`
Expected: ≥7 (the base patterns).

- [ ] **Step 5: Commit**

```bash
git add plugins/docs-audit/references/
git commit -m "feat(docs-audit): add reference documents (paths, schema, categories)"
```

---

## Task 3: Configuration Templates

**Goal:** Provide example config files and human-facing settings documentation so consumers know how to configure the plugin in their own marketplace repo.

**Files:**
- Create: `plugins/docs-audit/docs-audit.example.json`
- Create: `plugins/docs-audit/docs-audit.local.example.json`
- Create: `plugins/docs-audit/settings.example.md`

**Acceptance Criteria:**
- [ ] `docs-audit.example.json` parses as valid JSON with all schema fields populated with defaults
- [ ] `docs-audit.local.example.json` parses as valid JSON and shows local-override examples
- [ ] `settings.example.md` documents every field with type, default, and example

**Verify:** `jq . plugins/docs-audit/docs-audit.example.json` → no errors

**Steps:**

- [ ] **Step 1: Write `plugins/docs-audit/docs-audit.example.json`**

```json
{
  "label": "doc-audit",
  "loop_mode": "auto",
  "max_iterations": 10,
  "extra_audit_paths": [],
  "extra_operational_paths": [],
  "custom_linter": null
}
```

- [ ] **Step 2: Write `plugins/docs-audit/docs-audit.local.example.json`**

```json
{
  "loop_mode": "inline",
  "max_iterations": 3
}
```

- [ ] **Step 3: Write `plugins/docs-audit/settings.example.md`**

```markdown
# docs-audit Configuration

Place these files in the *consuming* repo's root (the repo where you run docs-audit), not inside the plugin directory.

## `.docs-audit.json` (committed; team-wide)

Shared, version-controlled configuration.

| Field | Type | Default | Description |
|---|---|---|---|
| `label` | string | `"doc-audit"` | GitHub issue label name (created on first run if missing) |
| `loop_mode` | string | `"auto"` | One of `"auto"`, `"ralph-loop"`, `"inline"`. `"auto"` detects ralph-loop and prefers it; `"ralph-loop"` requires it; `"inline"` skips detection |
| `max_iterations` | integer | `10` | Hard cap on convergence iterations |
| `extra_audit_paths` | array of strings | `[]` | Repo-relative paths added to the auto-fix scope (e.g., `["plans/", "docs/"]`) |
| `extra_operational_paths` | array of strings | `[]` | Repo-relative glob patterns added to the read-only denylist |
| `custom_linter` | string \| null | `null` | Optional path to a linter script invoked by the style sub-agent |

## `.docs-audit.local.json` (gitignored; per-developer)

Same schema as the shared file. Any field overrides the shared file. Common uses:
- Force `inline` mode locally for faster iteration
- Reduce `max_iterations` while debugging

## Repo example

For this marketplace, the shared file would be:

```json
{
  "extra_audit_paths": ["plans/", "plans-workspace/", "ci/"],
  "custom_linter": "ci/lint-skills.sh"
}
```

All other fields take defaults.

## Gitignore

Ensure `.docs-audit.local.json` and the `.docs-audit/` state directory are gitignored:

```
.docs-audit.local.json
.docs-audit/
```

The skill adds these patterns automatically on first run if they are absent.
```

- [ ] **Step 4: Verify JSON validity**

Run: `jq . plugins/docs-audit/docs-audit.example.json && jq . plugins/docs-audit/docs-audit.local.example.json`
Expected: pretty-printed JSON, no errors.

- [ ] **Step 5: Commit**

```bash
git add plugins/docs-audit/docs-audit.example.json plugins/docs-audit/docs-audit.local.example.json plugins/docs-audit/settings.example.md
git commit -m "feat(docs-audit): add config example templates and settings docs"
```

---

## Task 4: Config Loader Script

**Goal:** Write `load-config.sh` that merges `.docs-audit.json` and `.docs-audit.local.json` from the consuming repo's root, applies defaults for missing fields, and prints the merged config as JSON to stdout. Drive the implementation TDD.

**Files:**
- Create: `plugins/docs-audit/scripts/load-config.sh`
- Create: `plugins/docs-audit/tests/test-load-config.sh`
- Create: `plugins/docs-audit/tests/fixtures/config-shared-only.json`
- Create: `plugins/docs-audit/tests/fixtures/config-local-only.json`
- Create: `plugins/docs-audit/tests/fixtures/config-both/.docs-audit.json`
- Create: `plugins/docs-audit/tests/fixtures/config-both/.docs-audit.local.json`

**Acceptance Criteria:**
- [ ] Defaults applied when both files absent: returns the spec's full default schema
- [ ] Shared-only: shared values used, defaults filled for missing fields
- [ ] Local-only: local values used, defaults filled
- [ ] Both: local overrides shared field-by-field; arrays in local replace shared (no merging)
- [ ] Invalid JSON in either file: exits non-zero with an error to stderr
- [ ] Non-object JSON (empty file, array, scalar) in either file: exits non-zero with an error to stderr
- [ ] Test driver passes all scenarios (no-config, shared-only, local-only, both, invalid JSON, empty file, array, scalar)

**Verify:** `bash plugins/docs-audit/tests/test-load-config.sh` → "All tests passed"

**Steps:**

- [ ] **Step 1: Write the failing test**

Create `plugins/docs-audit/tests/test-load-config.sh`:

```bash
#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
LOAD="$PLUGIN_ROOT/scripts/load-config.sh"

PASS=0
FAIL=0

assert_eq() {
  local label="$1"; local expected="$2"; local actual="$3"
  if [[ "$expected" == "$actual" ]]; then
    echo "  PASS: $label"
    PASS=$((PASS+1))
  else
    echo "  FAIL: $label"
    echo "    expected: $expected"
    echo "    actual:   $actual"
    FAIL=$((FAIL+1))
  fi
}

with_tmpdir() {
  local fn="$1"
  local tmp; tmp=$(mktemp -d)
  local saved_pwd="$PWD"
  # Run in current shell (no subshell) so $PASS/$FAIL updates propagate.
  cd "$tmp"
  local rc=0
  "$fn" || rc=$?
  cd "$saved_pwd"
  rm -rf "$tmp"
  return $rc
}

# Scenario 1: no config files → all defaults
test_no_config() {
  local out; out=$(bash "$LOAD")
  assert_eq "no_config: label=doc-audit" "doc-audit" "$(echo "$out" | jq -r .label)"
  assert_eq "no_config: loop_mode=auto" "auto" "$(echo "$out" | jq -r .loop_mode)"
  assert_eq "no_config: max_iterations=10" "10" "$(echo "$out" | jq -r .max_iterations)"
  assert_eq "no_config: extra_audit_paths=[]" "[]" "$(echo "$out" | jq -c .extra_audit_paths)"
  assert_eq "no_config: extra_operational_paths=[]" "[]" "$(echo "$out" | jq -c .extra_operational_paths)"
  assert_eq "no_config: custom_linter=null" "null" "$(echo "$out" | jq -r .custom_linter)"
}
echo "TEST: no config files"
with_tmpdir test_no_config

# Scenario 2: shared only
test_shared_only() {
  cat > .docs-audit.json <<'JSON'
{"label":"my-label","max_iterations":5,"extra_audit_paths":["plans/"]}
JSON
  local out; out=$(bash "$LOAD")
  assert_eq "shared_only: label=my-label" "my-label" "$(echo "$out" | jq -r .label)"
  assert_eq "shared_only: max_iterations=5" "5" "$(echo "$out" | jq -r .max_iterations)"
  assert_eq "shared_only: loop_mode=auto (default)" "auto" "$(echo "$out" | jq -r .loop_mode)"
  assert_eq "shared_only: extra_audit_paths=[plans/]" '["plans/"]' "$(echo "$out" | jq -c .extra_audit_paths)"
}
echo "TEST: shared config only"
with_tmpdir test_shared_only

# Scenario 3: local only
test_local_only() {
  cat > .docs-audit.local.json <<'JSON'
{"loop_mode":"inline","max_iterations":2}
JSON
  local out; out=$(bash "$LOAD")
  assert_eq "local_only: loop_mode=inline" "inline" "$(echo "$out" | jq -r .loop_mode)"
  assert_eq "local_only: max_iterations=2" "2" "$(echo "$out" | jq -r .max_iterations)"
  assert_eq "local_only: label=doc-audit (default)" "doc-audit" "$(echo "$out" | jq -r .label)"
}
echo "TEST: local config only"
with_tmpdir test_local_only

# Scenario 4: both — local overrides
test_both() {
  cat > .docs-audit.json <<'JSON'
{"label":"shared-label","loop_mode":"ralph-loop","max_iterations":10,"extra_audit_paths":["plans/"]}
JSON
  cat > .docs-audit.local.json <<'JSON'
{"loop_mode":"inline","extra_audit_paths":["docs/"]}
JSON
  local out; out=$(bash "$LOAD")
  assert_eq "both: label from shared" "shared-label" "$(echo "$out" | jq -r .label)"
  assert_eq "both: loop_mode from local" "inline" "$(echo "$out" | jq -r .loop_mode)"
  assert_eq "both: max_iterations from shared" "10" "$(echo "$out" | jq -r .max_iterations)"
  assert_eq "both: extra_audit_paths replaced by local" '["docs/"]' "$(echo "$out" | jq -c .extra_audit_paths)"
}
echo "TEST: both files — local overrides"
with_tmpdir test_both

# Scenario 5: invalid JSON in shared
test_invalid_shared() {
  echo "{not valid json" > .docs-audit.json
  if bash "$LOAD" 2>/dev/null; then
    echo "  FAIL: invalid_shared: expected non-zero exit"
    FAIL=$((FAIL+1))
  else
    echo "  PASS: invalid_shared: exited non-zero"
    PASS=$((PASS+1))
  fi
}
echo "TEST: invalid JSON in shared file"
with_tmpdir test_invalid_shared

# Scenario 6: empty file in shared
test_empty_shared() {
  : > .docs-audit.json   # empty file
  if bash "$LOAD" 2>/dev/null; then
    echo "  FAIL: empty_shared: expected non-zero exit"
    FAIL=$((FAIL+1))
  else
    echo "  PASS: empty_shared: exited non-zero"
    PASS=$((PASS+1))
  fi
}
echo "TEST: empty JSON file in shared"
with_tmpdir test_empty_shared

# Scenario 7: JSON array (not object) in shared
test_array_shared() {
  echo '[1,2,3]' > .docs-audit.json
  if bash "$LOAD" 2>/dev/null; then
    echo "  FAIL: array_shared: expected non-zero exit"
    FAIL=$((FAIL+1))
  else
    echo "  PASS: array_shared: exited non-zero"
    PASS=$((PASS+1))
  fi
}
echo "TEST: JSON array (not object) in shared"
with_tmpdir test_array_shared

# Scenario 8: JSON scalar (not object) in shared
test_scalar_shared() {
  echo '"hello"' > .docs-audit.json
  if bash "$LOAD" 2>/dev/null; then
    echo "  FAIL: scalar_shared: expected non-zero exit"
    FAIL=$((FAIL+1))
  else
    echo "  PASS: scalar_shared: exited non-zero"
    PASS=$((PASS+1))
  fi
}
echo "TEST: JSON scalar (not object) in shared"
with_tmpdir test_scalar_shared

echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]] || exit 1
echo "All tests passed"
```

Make executable: `chmod +x plugins/docs-audit/tests/test-load-config.sh`

- [ ] **Step 2: Run test to verify it fails**

Run: `bash plugins/docs-audit/tests/test-load-config.sh`
Expected: errors (script doesn't exist yet).

- [ ] **Step 3: Write `plugins/docs-audit/scripts/load-config.sh`**

```bash
#!/usr/bin/env bash
# load-config.sh — merge .docs-audit.json + .docs-audit.local.json with defaults
# Reads from current working directory (the consuming repo's root).
# Writes merged config as JSON to stdout. Exits non-zero on invalid JSON.
set -euo pipefail

DEFAULTS='{
  "label": "doc-audit",
  "loop_mode": "auto",
  "max_iterations": 10,
  "extra_audit_paths": [],
  "extra_operational_paths": [],
  "custom_linter": null
}'

SHARED="${SHARED_CONFIG:-.docs-audit.json}"
LOCAL="${LOCAL_CONFIG:-.docs-audit.local.json}"

shared_json='{}'
local_json='{}'

if [[ -f "$SHARED" ]]; then
  if ! shared_json=$(jq -ce 'if type == "object" then . else error("not an object") end' < "$SHARED" 2>/dev/null); then
    echo "ERROR: $SHARED is not a valid JSON object" >&2
    exit 1
  fi
fi

if [[ -f "$LOCAL" ]]; then
  if ! local_json=$(jq -ce 'if type == "object" then . else error("not an object") end' < "$LOCAL" 2>/dev/null); then
    echo "ERROR: $LOCAL is not a valid JSON object" >&2
    exit 1
  fi
fi

# Merge order: defaults <- shared <- local
# jq's `*` operator does deep merge for objects but replaces arrays/scalars,
# which matches our spec (local arrays replace shared arrays).
echo "$DEFAULTS" | jq --argjson s "$shared_json" --argjson l "$local_json" '. * $s * $l'
```

Make executable: `chmod +x plugins/docs-audit/scripts/load-config.sh`

- [ ] **Step 4: Run test to verify it passes**

Run: `bash plugins/docs-audit/tests/test-load-config.sh`
Expected: "All tests passed"

- [ ] **Step 5: Commit**

```bash
git add plugins/docs-audit/scripts/load-config.sh plugins/docs-audit/tests/test-load-config.sh
git commit -m "feat(docs-audit): add config loader with merge semantics + tests"
```

---

## Task 5: Denylist Matcher Script

**Goal:** Write `match-denylist.sh` that exits 0 when a given path matches the operational denylist (base patterns + `extra_operational_paths` from config), exits 1 otherwise. This is the single source of truth used by the auto-fix gate.

**Files:**
- Create: `plugins/docs-audit/scripts/match-denylist.sh`
- Create: `plugins/docs-audit/tests/test-match-denylist.sh`

**Acceptance Criteria:**
- [ ] Matches all seven base patterns from `references/operational-paths.md`
- [ ] Matches `extra_operational_paths` from config when present
- [ ] Returns 1 (no match) for paths like `README.md`, `plugins/foo/README.md`, `plans/01.md`
- [ ] Returns 0 for `plugins/foo/skills/bar/SKILL.md`, `plugins/foo/agents/baz.md`, `CLAUDE.md`, `.claude-plugin/marketplace.json`
- [ ] Test driver passes all scenarios

**Verify:** `bash plugins/docs-audit/tests/test-match-denylist.sh` → "All tests passed"

**Steps:**

- [ ] **Step 1: Write the failing test**

Create `plugins/docs-audit/tests/test-match-denylist.sh`:

```bash
#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
MATCH="$PLUGIN_ROOT/scripts/match-denylist.sh"

PASS=0
FAIL=0

expect_match() {
  local path="$1"; local label="${2:-$path}"
  if bash "$MATCH" "$path" >/dev/null 2>&1; then
    echo "  PASS: $label (matched)"
    PASS=$((PASS+1))
  else
    echo "  FAIL: $label (expected match, did not)"
    FAIL=$((FAIL+1))
  fi
}

expect_no_match() {
  local path="$1"; local label="${2:-$path}"
  if ! bash "$MATCH" "$path" >/dev/null 2>&1; then
    echo "  PASS: $label (no match)"
    PASS=$((PASS+1))
  else
    echo "  FAIL: $label (expected no match, but matched)"
    FAIL=$((FAIL+1))
  fi
}

echo "TEST: base patterns match"
expect_match "plugins/jira-workflow/skills/jira-find/SKILL.md" "skills/SKILL.md"
expect_match "plugins/jira-workflow/agents/jira-context-analyzer.md" "agents/*.md"
expect_match "plugins/jira-workflow/hooks/hooks.json" "hooks/hooks.json"
expect_match "plugins/jira-workflow/hooks/scripts/foo.sh" "hooks/scripts/*"
expect_match "plugins/jira-workflow/references/conventions.md" "references/*.md"
expect_match "plugins/jira-workflow/.claude-plugin/plugin.json" "plugin.json"
expect_match ".claude-plugin/marketplace.json" "marketplace.json"
expect_match "CLAUDE.md" "root CLAUDE.md"
expect_match "plugins/foo/CLAUDE.md" "nested CLAUDE.md"

echo "TEST: human-facing paths do not match"
expect_no_match "README.md" "root README"
expect_no_match "plugins/jira-workflow/README.md" "plugin README"
expect_no_match "plugins/jira-workflow/settings.example.md" "settings example"
expect_no_match "plans/01-foo.md" "plans/"
expect_no_match "docs/specs/foo.md" "docs/"

echo "TEST: extra_operational_paths via config"
tmp=$(mktemp -d); trap "rm -rf '$tmp'" EXIT
saved_pwd="$PWD"
cd "$tmp"
cat > .docs-audit.json <<'JSON'
{"extra_operational_paths":["secret/**","internal/*.md"]}
JSON
if bash "$MATCH" "secret/foo.md" >/dev/null 2>&1; then
  echo "  PASS: extra path secret/foo.md matched"
  PASS=$((PASS+1))
else
  echo "  FAIL: extra path secret/foo.md did not match"
  FAIL=$((FAIL+1))
fi
if bash "$MATCH" "internal/note.md" >/dev/null 2>&1; then
  echo "  PASS: extra path internal/note.md matched"
  PASS=$((PASS+1))
else
  echo "  FAIL: extra path internal/note.md did not match"
  FAIL=$((FAIL+1))
fi
if bash "$MATCH" "public/note.md" >/dev/null 2>&1; then
  echo "  FAIL: public/note.md should not match"
  FAIL=$((FAIL+1))
else
  echo "  PASS: public/note.md correctly did not match"
  PASS=$((PASS+1))
fi
cd "$saved_pwd"

echo "TEST: malformed extra_operational_paths — warns and falls back"
tmp=$(mktemp -d); trap "rm -rf '$tmp'" EXIT
saved_pwd="$PWD"
cd "$tmp"

# Case A: not-an-array value
echo '{"extra_operational_paths":"oops-string-not-array"}' > .docs-audit.json
err=$(bash "$MATCH" "secrets/foo.md" 2>&1 >/dev/null) && rc=0 || rc=$?
if [[ "$rc" == "1" && "$err" == *"WARN"* ]]; then
  echo "  PASS: malformed array type warns and exits 1 for non-base path"
  PASS=$((PASS+1))
else
  echo "  FAIL: expected exit 1 + WARN; got rc=$rc err='$err'"
  FAIL=$((FAIL+1))
fi

# Case B: malformed JSON
echo '{not valid json' > .docs-audit.json
err=$(bash "$MATCH" "secrets/foo.md" 2>&1 >/dev/null) && rc=0 || rc=$?
if [[ "$rc" == "1" && "$err" == *"WARN"* ]]; then
  echo "  PASS: malformed JSON warns and exits 1 for non-base path"
  PASS=$((PASS+1))
else
  echo "  FAIL: expected exit 1 + WARN; got rc=$rc err='$err'"
  FAIL=$((FAIL+1))
fi

cd "$saved_pwd"

echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]] || exit 1
echo "All tests passed"
```

Make executable: `chmod +x plugins/docs-audit/tests/test-match-denylist.sh`

- [ ] **Step 2: Run test to verify it fails**

Run: `bash plugins/docs-audit/tests/test-match-denylist.sh`
Expected: errors (script doesn't exist yet).

- [ ] **Step 3: Write `plugins/docs-audit/scripts/match-denylist.sh`**

```bash
#!/usr/bin/env bash
# match-denylist.sh — exit 0 if path matches operational denylist, 1 otherwise.
# Operational denylist = base patterns from references/operational-paths.md
#                       + extra_operational_paths from .docs-audit.json (if present).
# Usage: match-denylist.sh <path>
# Reads config from current working directory (the consuming repo's root).
set -euo pipefail

PATH_ARG="${1:?usage: match-denylist.sh <path>}"

# Base patterns — keep in sync with references/operational-paths.md.
# Note: bash globstar `**` in `[[ ]]` requires at least one path segment, so
# we include explicit top-level / direct-child siblings for SKILL.md, the
# agents pattern, and CLAUDE.md. Same operational categories, more bash
# globstar coverage.
BASE_PATTERNS=(
  'SKILL.md'
  '**/SKILL.md'
  '**/agents/*.md'
  '**/agents/**/*.md'
  '**/hooks/**'
  '**/references/**'
  '**/.claude-plugin/**'
  '.claude-plugin/**'
  'CLAUDE.md'
  '**/CLAUDE.md'
)

# Load extra patterns from config if present
EXTRA_PATTERNS=()

load_extras_from() {
  local file="$1"
  [[ -f "$file" ]] || return 0
  local extras_raw
  if ! extras_raw=$(jq -e '.extra_operational_paths // [] | if type == "array" then . else error("not array") end' -c "$file" 2>&1); then
    echo "WARN: $file: extra_operational_paths is malformed or wrong type — using base patterns only ($extras_raw)" >&2
    return 0
  fi
  while IFS= read -r p; do
    [[ -n "$p" ]] && EXTRA_PATTERNS+=("$p")
  done < <(echo "$extras_raw" | jq -r '.[]')
}

# Union-merge extras across shared + local files (vs load-config.sh's replace-merge).
# Rationale: for a denylist, a local override should add protection, never strip it.
load_extras_from .docs-audit.json
load_extras_from .docs-audit.local.json

# Glob match function — uses bash extglob with globstar enabled.
shopt -s globstar extglob nullglob

matches() {
  local pattern="$1"; local path="$2"
  # shellcheck disable=SC2053
  [[ "$path" == $pattern ]]
}

for pattern in "${BASE_PATTERNS[@]}" "${EXTRA_PATTERNS[@]}"; do
  if matches "$pattern" "$PATH_ARG"; then
    exit 0
  fi
done

exit 1
```

Make executable: `chmod +x plugins/docs-audit/scripts/match-denylist.sh`

- [ ] **Step 4: Run test to verify it passes**

Run: `bash plugins/docs-audit/tests/test-match-denylist.sh`
Expected: "All tests passed"

- [ ] **Step 5: Commit**

```bash
git add plugins/docs-audit/scripts/match-denylist.sh plugins/docs-audit/tests/test-match-denylist.sh
git commit -m "feat(docs-audit): add operational denylist matcher with glob patterns + tests"
```

---

## Task 6: Iteration State Machine Script

**Goal:** Write `iterate.sh` that manages the per-run state directory, applies auto-fixes filtered by the denylist, and reports convergence status. Three subcommands: `start`, `apply-fixes`, `check-convergence`.

**Files:**
- Create: `plugins/docs-audit/scripts/iterate.sh`
- Create: `plugins/docs-audit/tests/test-iterate.sh`

**Acceptance Criteria:**
- [ ] `iterate.sh start` creates `.docs-audit/state/run-<UTC-timestamp>/` and `iteration-1/` on first call; reuses existing run dir on subsequent calls; archives runs whose `run-meta.json` is older than 24 hours so a crashed prior run cannot pin every future invocation; prints `RUN_DIR=...` and `ITERATION=N` to stdout
- [ ] `iterate.sh apply-fixes <run-dir> <iteration>` reads `iteration-N/findings.jsonl`, gates each `auto` finding via `match-denylist.sh` with **defense-in-depth fail-closed semantics** (only an explicit allow rc=1 lets the fix through; rc=0 denies, any other rc — including a crash — is treated as deny with a warning), applies fixes for paths that pass the gate, **stages only those exact paths** (no `git add -A`) so dirty working-tree state and `.docs-audit/state/` runtime files are never swept into audit commits, commits per category, returns count of applied fixes
- [ ] `iterate.sh apply-fixes` tolerates malformed `findings.jsonl` lines (non-JSON-object lines are silently skipped), missing `converged_streak` in run-meta.json (defaults to 0), and failed `patch` invocations (no `.orig`/`.rej` artifacts leak via `--no-backup-if-mismatch -r -`)
- [ ] `iterate.sh check-convergence <run-dir> <iteration> <max-iter>` reads summary.json files, increments converged_streak when iteration had zero findings AND zero fixes, resets to 0 otherwise; outputs `DONE`, `TIMEOUT`, or `CONTINUE`
- [ ] Test driver passes all scenarios using mocked findings, including dirty-working-tree isolation, malformed-findings tolerance, missing-streak default, and failed-patch artifact suppression
- [ ] No real GitHub or LLM calls in tests

**Verify:** `bash plugins/docs-audit/tests/test-iterate.sh` → "All tests passed"

**Steps:**

- [ ] **Step 1: Write the failing test**

Create `plugins/docs-audit/tests/test-iterate.sh`:

```bash
#!/usr/bin/env bash
# Test drivers use `-uo` (not `-euo`) so failing assertions don't abort the
# script before cleanup; the trailing `[[ $FAIL -eq 0 ]] || exit 1` gate
# enforces the pass/fail contract instead.
set -uo pipefail

# Neutralize the user's global/system git config so tests are hermetic.
# Without this, a user-level ~/.gitignore that ignores e.g. `foo/` would silently
# swallow `git add -- <path>` calls inside iterate.sh and make assertions flaky.
export GIT_CONFIG_GLOBAL=/dev/null
export GIT_CONFIG_SYSTEM=/dev/null

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
ITERATE="$PLUGIN_ROOT/scripts/iterate.sh"

PASS=0
FAIL=0

assert_eq() {
  local label="$1"; local expected="$2"; local actual="$3"
  if [[ "$expected" == "$actual" ]]; then
    echo "  PASS: $label"
    PASS=$((PASS+1))
  else
    echo "  FAIL: $label (expected '$expected', got '$actual')"
    FAIL=$((FAIL+1))
  fi
}

setup_repo() {
  local tmp; tmp=$(mktemp -d)
  ( cd "$tmp"
    git init -q
    git config user.email "test@example.com"
    git config user.name "Test"
    echo "# Root README" > README.md
    mkdir -p plugins/foo/skills/bar
    printf -- '---\nname: bar\ndescription: ...\n---\n' > plugins/foo/skills/bar/SKILL.md
    echo "# Plugin Foo" > plugins/foo/README.md
    git add -A && git commit -q -m "init"
  )
  echo "$tmp"
}


# Scenario 1: start creates run dir
test_start_first() {
  local repo; repo=$(setup_repo)
  local saved_pwd="$PWD"
  cd "$repo"
  local out; out=$(bash "$ITERATE" start)
  local run_dir; run_dir=$(echo "$out" | grep '^RUN_DIR=' | cut -d= -f2)
  local iter; iter=$(echo "$out" | grep '^ITERATION=' | cut -d= -f2)
  assert_eq "start_first: ITERATION=1" "1" "$iter"
  if [[ -d "$run_dir/iteration-1" ]]; then
    echo "  PASS: start_first: iteration-1 dir created"; PASS=$((PASS+1))
  else
    echo "  FAIL: start_first: iteration-1 dir missing"; FAIL=$((FAIL+1))
  fi
  if [[ -f "$run_dir/run-meta.json" ]]; then
    echo "  PASS: start_first: run-meta.json created"; PASS=$((PASS+1))
  else
    echo "  FAIL: start_first: run-meta.json missing"; FAIL=$((FAIL+1))
  fi
  cd "$saved_pwd"
  rm -rf "$repo"
}
echo "TEST: iterate.sh start (first call)"
test_start_first

# Scenario 2: start reuses run dir, increments iteration
test_start_subsequent() {
  local repo; repo=$(setup_repo)
  local saved_pwd="$PWD"
  cd "$repo"
  bash "$ITERATE" start >/dev/null
  # Mark iteration-1 done
  local run_dir; run_dir=$(ls -d .docs-audit/state/run-* | head -1)
  echo '{"findings_count":0,"auto_fixed_count":0}' > "$run_dir/iteration-1/summary.json"
  local out; out=$(bash "$ITERATE" start)
  local iter; iter=$(echo "$out" | grep '^ITERATION=' | cut -d= -f2)
  assert_eq "start_subsequent: ITERATION=2" "2" "$iter"
  cd "$saved_pwd"
  rm -rf "$repo"
}
echo "TEST: iterate.sh start (subsequent call)"
test_start_subsequent

# Scenario 3: apply-fixes gates operational paths
test_apply_fixes_gate() {
  local repo; repo=$(setup_repo)
  local saved_pwd="$PWD"
  cd "$repo"
  bash "$ITERATE" start >/dev/null
  local run_dir; run_dir=$(ls -d .docs-audit/state/run-* | head -1)
  local iter_dir="$run_dir/iteration-1"
  # Two findings — one human-facing (auto-fixable), one operational (must be filtered)
  cat > "$iter_dir/findings.jsonl" <<'JSONL'
{"category":"coverage","severity":"low","files":["plugins/foo/README.md"],"description":"missing skill","recommendation":"add bullet","fix_class":"auto","auto_fix":{"operation":"append","path":"plugins/foo/README.md","diff":"\n- bar — does things\n"}}
{"category":"drift","severity":"low","files":["plugins/foo/skills/bar/SKILL.md"],"description":"stale desc","recommendation":"update","fix_class":"auto","auto_fix":{"operation":"append","path":"plugins/foo/skills/bar/SKILL.md","diff":"\n# extra\n"}}
JSONL
  local applied; applied=$(bash "$ITERATE" apply-fixes "$run_dir" 1)
  assert_eq "apply_fixes_gate: applied=1" "1" "$applied"
  if grep -q "bar — does things" plugins/foo/README.md; then
    echo "  PASS: apply_fixes_gate: human-facing fix applied"; PASS=$((PASS+1))
  else
    echo "  FAIL: apply_fixes_gate: human-facing fix not applied"; FAIL=$((FAIL+1))
  fi
  if grep -q "# extra" plugins/foo/skills/bar/SKILL.md; then
    echo "  FAIL: apply_fixes_gate: SKILL.md was modified — denylist failed"; FAIL=$((FAIL+1))
  else
    echo "  PASS: apply_fixes_gate: SKILL.md was NOT modified"; PASS=$((PASS+1))
  fi
  cd "$saved_pwd"
  rm -rf "$repo"
}
echo "TEST: apply-fixes respects denylist"
test_apply_fixes_gate

# Scenario 4: check-convergence outputs CONTINUE/DONE/TIMEOUT
test_check_convergence() {
  local repo; repo=$(setup_repo)
  local saved_pwd="$PWD"
  cd "$repo"
  bash "$ITERATE" start >/dev/null
  local run_dir; run_dir=$(ls -d .docs-audit/state/run-* | head -1)
  # iteration 1: 5 findings, 3 fixes → CONTINUE, streak resets
  echo '{"findings_count":5,"auto_fixed_count":3}' > "$run_dir/iteration-1/summary.json"
  local out; out=$(bash "$ITERATE" check-convergence "$run_dir" 1 10)
  assert_eq "convergence: nonzero → CONTINUE" "CONTINUE" "$out"
  # Set up iteration 2 with zero adds
  mkdir -p "$run_dir/iteration-2"
  echo '{"findings_count":0,"auto_fixed_count":0}' > "$run_dir/iteration-2/summary.json"
  out=$(bash "$ITERATE" check-convergence "$run_dir" 2 10)
  assert_eq "convergence: first zero → CONTINUE (streak=1)" "CONTINUE" "$out"
  mkdir -p "$run_dir/iteration-3"
  echo '{"findings_count":0,"auto_fixed_count":0}' > "$run_dir/iteration-3/summary.json"
  out=$(bash "$ITERATE" check-convergence "$run_dir" 3 10)
  assert_eq "convergence: second zero → DONE (streak=2)" "DONE" "$out"
  # Timeout case
  mkdir -p "$run_dir/iteration-10"
  echo '{"findings_count":1,"auto_fixed_count":0}' > "$run_dir/iteration-10/summary.json"
  out=$(bash "$ITERATE" check-convergence "$run_dir" 10 10)
  assert_eq "convergence: at max → TIMEOUT" "TIMEOUT" "$out"
  cd "$saved_pwd"
  rm -rf "$repo"
}
echo "TEST: check-convergence state machine"
test_check_convergence

# Scenario 5: apply-fixes leaves dirty working-tree state untouched.
# Regression test for the `git add -A` hijack bug — only audit-applied paths
# should be staged into the per-category commit, never developer WIP or the
# plugin's own .docs-audit/state/ runtime files.
test_dirty_working_tree() {
  local repo; repo=$(setup_repo)
  local saved_pwd="$PWD"
  cd "$repo"
  # Developer has WIP unrelated to the audit.
  echo "WIP edit by developer" >> README.md
  echo "# brand new file" > UNRELATED_WIP.md
  bash "$ITERATE" start >/dev/null
  local run_dir; run_dir=$(ls -d .docs-audit/state/run-* | head -1)
  local iter_dir="$run_dir/iteration-1"
  cat > "$iter_dir/findings.jsonl" <<'JSONL'
{"category":"coverage","severity":"low","files":["plugins/foo/README.md"],"description":"missing skill","recommendation":"add bullet","fix_class":"auto","auto_fix":{"operation":"append","path":"plugins/foo/README.md","diff":"\n- bar — does things\n"}}
JSONL
  local applied; applied=$(bash "$ITERATE" apply-fixes "$run_dir" 1)
  assert_eq "dirty_working_tree: applied=1" "1" "$applied"
  # The audit's commit must include only plugins/foo/README.md.
  local committed_files; committed_files=$(git log -1 --name-only --pretty=format: | sed '/^$/d' | sort)
  assert_eq "dirty_working_tree: only audit path committed" "plugins/foo/README.md" "$committed_files"
  # Developer's WIP edit must still be unstaged.
  if git diff --quiet -- README.md; then
    echo "  FAIL: dirty_working_tree: README.md WIP edit was swept into commit"; FAIL=$((FAIL+1))
  else
    echo "  PASS: dirty_working_tree: README.md WIP edit still unstaged"; PASS=$((PASS+1))
  fi
  # Untracked WIP file must still be untracked (not committed).
  if git ls-files --error-unmatch UNRELATED_WIP.md >/dev/null 2>&1; then
    echo "  FAIL: dirty_working_tree: UNRELATED_WIP.md was committed"; FAIL=$((FAIL+1))
  else
    echo "  PASS: dirty_working_tree: UNRELATED_WIP.md still untracked"; PASS=$((PASS+1))
  fi
  # .docs-audit/state/ runtime files must not be committed.
  if git ls-files --error-unmatch .docs-audit/state/ >/dev/null 2>&1; then
    echo "  FAIL: dirty_working_tree: .docs-audit/state/ was committed"; FAIL=$((FAIL+1))
  else
    echo "  PASS: dirty_working_tree: .docs-audit/state/ not committed"; PASS=$((PASS+1))
  fi
  cd "$saved_pwd"
  rm -rf "$repo"
}
echo "TEST: apply-fixes does not hijack dirty working tree"
test_dirty_working_tree

# Scenario 6: apply-fixes tolerates malformed findings.jsonl lines.
# Regression test for `set -euo pipefail` + jq exit 5 on non-JSON input.
test_malformed_findings() {
  local repo; repo=$(setup_repo)
  local saved_pwd="$PWD"
  cd "$repo"
  bash "$ITERATE" start >/dev/null
  local run_dir; run_dir=$(ls -d .docs-audit/state/run-* | head -1)
  local iter_dir="$run_dir/iteration-1"
  # One valid line, one garbage line, one valid line again.
  cat > "$iter_dir/findings.jsonl" <<'JSONL'
{"category":"coverage","severity":"low","files":["plugins/foo/README.md"],"description":"missing","recommendation":"add","fix_class":"auto","auto_fix":{"operation":"append","path":"plugins/foo/README.md","diff":"\n- valid line 1\n"}}
this is not json at all — should be skipped
{"category":"coverage","severity":"low","files":["README.md"],"description":"missing","recommendation":"add","fix_class":"auto","auto_fix":{"operation":"append","path":"README.md","diff":"\n- valid line 2\n"}}
JSONL
  local applied; applied=$(bash "$ITERATE" apply-fixes "$run_dir" 1)
  assert_eq "malformed_findings: applied=2 (garbage line skipped)" "2" "$applied"
  if grep -q "valid line 1" plugins/foo/README.md; then
    echo "  PASS: malformed_findings: first valid finding applied"; PASS=$((PASS+1))
  else
    echo "  FAIL: malformed_findings: first valid finding not applied"; FAIL=$((FAIL+1))
  fi
  if grep -q "valid line 2" README.md; then
    echo "  PASS: malformed_findings: second valid finding applied"; PASS=$((PASS+1))
  else
    echo "  FAIL: malformed_findings: second valid finding not applied"; FAIL=$((FAIL+1))
  fi
  cd "$saved_pwd"
  rm -rf "$repo"
}
echo "TEST: apply-fixes tolerates malformed findings.jsonl lines"
test_malformed_findings

# Scenario 7: check-convergence tolerates a run-meta.json missing converged_streak.
# Regression test for `set -u` + literal "null" arithmetic.
test_missing_streak_field() {
  local repo; repo=$(setup_repo)
  local saved_pwd="$PWD"
  cd "$repo"
  bash "$ITERATE" start >/dev/null
  local run_dir; run_dir=$(ls -d .docs-audit/state/run-* | head -1)
  # Strip converged_streak from run-meta.json.
  local meta="$run_dir/run-meta.json"
  jq 'del(.converged_streak)' "$meta" > "$meta.tmp" && mv "$meta.tmp" "$meta"
  echo '{"findings_count":0,"auto_fixed_count":0}' > "$run_dir/iteration-1/summary.json"
  local out; out=$(bash "$ITERATE" check-convergence "$run_dir" 1 10)
  assert_eq "missing_streak_field: first zero → CONTINUE (streak=1 from default 0)" "CONTINUE" "$out"
  # And run-meta.json should now have streak=1 written back.
  local streak_after; streak_after=$(jq -r '.converged_streak' "$meta")
  assert_eq "missing_streak_field: streak written back as 1" "1" "$streak_after"
  cd "$saved_pwd"
  rm -rf "$repo"
}
echo "TEST: check-convergence handles missing converged_streak"
test_missing_streak_field

# Scenario 8: a failed `patch` leaves no .orig or .rej artifacts.
test_failed_patch_no_artifacts() {
  local repo; repo=$(setup_repo)
  local saved_pwd="$PWD"
  cd "$repo"
  bash "$ITERATE" start >/dev/null
  local run_dir; run_dir=$(ls -d .docs-audit/state/run-* | head -1)
  local iter_dir="$run_dir/iteration-1"
  # An `edit` finding whose unified diff will not apply (wrong context lines).
  cat > "$iter_dir/findings.jsonl" <<'JSONL'
{"category":"drift","severity":"low","files":["README.md"],"description":"stale","recommendation":"refresh","fix_class":"auto","auto_fix":{"operation":"edit","path":"README.md","diff":"--- README.md\n+++ README.md\n@@ -1,1 +1,1 @@\n-CONTEXT THAT DOES NOT EXIST\n+REPLACEMENT\n"}}
JSONL
  local applied; applied=$(bash "$ITERATE" apply-fixes "$run_dir" 1)
  assert_eq "failed_patch_no_artifacts: applied=0" "0" "$applied"
  # No .orig or .rej files anywhere under the repo.
  local orig_count; orig_count=$(find . -name '*.orig' -not -path './.git/*' 2>/dev/null | wc -l | tr -d ' ')
  assert_eq "failed_patch_no_artifacts: zero .orig files" "0" "$orig_count"
  local rej_count; rej_count=$(find . -name '*.rej' -not -path './.git/*' 2>/dev/null | wc -l | tr -d ' ')
  assert_eq "failed_patch_no_artifacts: zero .rej files" "0" "$rej_count"
  cd "$saved_pwd"
  rm -rf "$repo"
}
echo "TEST: failed patch leaves no .orig or .rej artifacts"
test_failed_patch_no_artifacts

echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]] || exit 1
echo "All tests passed"
```

Make executable: `chmod +x plugins/docs-audit/tests/test-iterate.sh`

- [ ] **Step 2: Run test to verify it fails**

Run: `bash plugins/docs-audit/tests/test-iterate.sh`
Expected: errors.

- [ ] **Step 3: Write `plugins/docs-audit/scripts/iterate.sh`**

```bash
#!/usr/bin/env bash
# iterate.sh — state machine for the docs-audit convergence loop.
# Subcommands: start | apply-fixes | check-convergence
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MATCH_DENYLIST="$SCRIPT_DIR/match-denylist.sh"

cmd_start() {
  mkdir -p .docs-audit/state
  local existing
  # Pick the newest run dir (lex-largest by timestamp suffix). `ls -dt` orders by mtime.
  existing=$(ls -dt .docs-audit/state/run-* 2>/dev/null | head -1 || true)
  # Archive runs older than 24 hours so a crashed prior run doesn't pin every future
  # invocation to a stale directory.
  if [[ -n "$existing" ]] && [[ -f "$existing/run-meta.json" ]]; then
    local mtime
    mtime=$(stat -f %m "$existing/run-meta.json" 2>/dev/null \
         || stat -c %Y "$existing/run-meta.json" 2>/dev/null \
         || date +%s)
    local meta_age=$(( $(date +%s) - mtime ))
    if (( meta_age > 86400 )); then
      mkdir -p .docs-audit/state/archive
      mv "$existing" .docs-audit/state/archive/
      existing=""
    fi
  fi
  if [[ -z "$existing" ]] || [[ ! -f "$existing/run-meta.json" ]]; then
    local ts; ts=$(date -u +%Y-%m-%dT%H%M%S)
    local run_dir=".docs-audit/state/run-$ts"
    mkdir -p "$run_dir/iteration-1"
    local sha; sha=$(git rev-parse --short HEAD 2>/dev/null || echo "unknown")
    cat > "$run_dir/run-meta.json" <<JSON
{"start_time":"$ts","repo_sha":"$sha","converged_streak":0}
JSON
    echo "RUN_DIR=$run_dir"
    echo "ITERATION=1"
    return 0
  fi
  # Determine next iteration: highest existing iteration-N with summary.json + 1
  local last=0
  for d in "$existing"/iteration-*; do
    [[ -f "$d/summary.json" ]] || continue
    local n="${d##*iteration-}"
    (( n > last )) && last=$n
  done
  local next=$((last + 1))
  mkdir -p "$existing/iteration-$next"
  echo "RUN_DIR=$existing"
  echo "ITERATION=$next"
}

cmd_apply_fixes() {
  local run_dir="${1:?usage: apply-fixes <run-dir> <iteration>}"
  local iter="${2:?usage: apply-fixes <run-dir> <iteration>}"
  local findings="$run_dir/iteration-$iter/findings.jsonl"
  if [[ ! -f "$findings" ]]; then
    echo 0
    return 0
  fi
  local applied=0
  # Process category-by-category so each category gets its own commit.
  # Use `select(type=="object")` so a malformed line in findings.jsonl doesn't
  # crash the whole pipeline under `set -euo pipefail`.
  local categories
  categories=$(jq -r 'select(type=="object") | .category // empty' < "$findings" 2>/dev/null | sort -u || true)
  while IFS= read -r cat; do
    [[ -z "$cat" ]] && continue
    local applied_cat=0
    local applied_paths=()
    while IFS= read -r line; do
      [[ -z "$line" ]] && continue
      # Skip non-JSON-object lines silently — they would otherwise abort jq.
      echo "$line" | jq -e 'type=="object"' >/dev/null 2>&1 || continue
      [[ "$(echo "$line" | jq -r '.category // empty')" == "$cat" ]] || continue
      local fix_class; fix_class=$(echo "$line" | jq -r '.fix_class // "flag-only"')
      [[ "$fix_class" == "auto" ]] || continue
      local path; path=$(echo "$line" | jq -r '.auto_fix.path')
      local op; op=$(echo "$line" | jq -r '.auto_fix.operation')
      local diff; diff=$(echo "$line" | jq -r '.auto_fix.diff')
      # Defense-in-depth gate: even if classified auto, refuse if path is operational.
      # Fail-closed: only treat exit 1 (explicit allow) as a green light. Any other
      # rc — including a crash of match-denylist.sh — is treated as deny.
      local match_rc=0
      bash "$MATCH_DENYLIST" "$path" >/dev/null 2>&1 || match_rc=$?
      case "$match_rc" in
        0) continue ;;  # explicitly denied
        1) : ;;          # explicitly allowed
        *)
          echo "WARN: match-denylist.sh crashed (rc=$match_rc) for path '$path' — refusing fix" >&2
          continue
          ;;
      esac
      case "$op" in
        append)
          printf '%s' "$diff" >> "$path"
          ;;
        create)
          mkdir -p "$(dirname "$path")"
          printf '%s' "$diff" > "$path"
          ;;
        edit)
          # diff is a unified diff; apply with patch -p0. `--no-backup-if-mismatch`
          # suppresses .orig files; `-r -` discards .rej rather than leaving them.
          echo "$diff" | patch --no-backup-if-mismatch -r - -p0 "$path" >/dev/null 2>&1 || continue
          ;;
        *)
          continue
          ;;
      esac
      applied=$((applied + 1))
      applied_cat=$((applied_cat + 1))
      applied_paths+=("$path")
    done < "$findings"
    if (( applied_cat > 0 )); then
      # Stage only the paths we actually fixed — never `git add -A`, which would
      # sweep up developer WIP and `.docs-audit/state/` runtime files.
      git add -- "${applied_paths[@]}"
      git diff --cached --quiet || git commit -q -m "chore(docs): freshness audit auto-fixes — $cat"
    fi
  done <<<"$categories"
  echo "$applied"
}

cmd_check_convergence() {
  local run_dir="${1:?usage: check-convergence <run-dir> <iteration> <max>}"
  local iter="${2:?...}"
  local max="${3:?...}"
  local summary="$run_dir/iteration-$iter/summary.json"
  if [[ ! -f "$summary" ]]; then
    echo "ERROR: missing $summary" >&2
    return 1
  fi
  local f; f=$(jq -r '.findings_count' "$summary")
  local a; a=$(jq -r '.auto_fixed_count' "$summary")
  local meta="$run_dir/run-meta.json"
  # `// 0` defaults missing/null streak to 0 so arithmetic doesn't trip `set -u`.
  local streak; streak=$(jq -r '.converged_streak // 0' "$meta")
  if [[ "$f" == "0" && "$a" == "0" ]]; then
    streak=$((streak + 1))
  else
    streak=0
  fi
  jq --argjson s "$streak" '.converged_streak = $s' "$meta" > "$meta.tmp" && mv "$meta.tmp" "$meta"
  if (( streak >= 2 )); then
    echo "DONE"
  elif (( iter >= max )); then
    echo "TIMEOUT"
  else
    echo "CONTINUE"
  fi
}

case "${1:?usage: iterate.sh start|apply-fixes|check-convergence}" in
  start) cmd_start ;;
  apply-fixes) shift; cmd_apply_fixes "$@" ;;
  check-convergence) shift; cmd_check_convergence "$@" ;;
  *) echo "ERROR: unknown subcommand $1" >&2; exit 1 ;;
esac
```

Make executable: `chmod +x plugins/docs-audit/scripts/iterate.sh`

- [ ] **Step 4: Run test to verify it passes**

Run: `bash plugins/docs-audit/tests/test-iterate.sh`
Expected: "All tests passed"

- [ ] **Step 5: Commit**

```bash
git add plugins/docs-audit/scripts/iterate.sh plugins/docs-audit/tests/test-iterate.sh
git commit -m "feat(docs-audit): add iteration state machine with denylist-gated auto-fix + tests"
```

---

## Task 7: GitHub Helper Scripts

**Goal:** Write `ensure-label.sh` (idempotent label setup using `gh` CLI; no MCP equivalent currently exists for label creation) and `create-issue-fallback.sh` (the `gh` CLI fallback used when the GitHub MCP server is unavailable).

**Files:**
- Create: `plugins/docs-audit/scripts/ensure-label.sh`
- Create: `plugins/docs-audit/scripts/create-issue-fallback.sh`
- Create: `plugins/docs-audit/tests/test-ensure-label.sh`
- Create: `plugins/docs-audit/tests/test-create-issue-fallback.sh`
- Create: `plugins/docs-audit/tests/fixtures/gh-stub.sh`

**Acceptance Criteria:**
- [ ] `ensure-label.sh <label>` is idempotent: creates the label if missing, no-op if present
- [ ] `create-issue-fallback.sh <label> <title> <body-file>` calls `gh issue create` with correct flags
- [ ] Tests use a stubbed `gh` binary on `PATH` to record invocations and simulate responses
- [ ] No real GitHub API calls in tests

**Verify:** `bash plugins/docs-audit/tests/test-ensure-label.sh && bash plugins/docs-audit/tests/test-create-issue-fallback.sh` → both "All tests passed"

**Steps:**

- [ ] **Step 1: Write the gh stub fixture**

Create `plugins/docs-audit/tests/fixtures/gh-stub.sh`:

```bash
#!/usr/bin/env bash
# gh-stub.sh — recorded fake `gh` for tests.
# Behavior controlled by env vars:
#   GH_STUB_LABEL_LIST: newline-separated label names that "exist"
#   GH_STUB_LABEL_CREATE_FAIL: if "1", `gh label create` exits 1
#   GH_STUB_RECORD: file path to append recorded invocations to
set -euo pipefail

if [[ -n "${GH_STUB_RECORD:-}" ]]; then
  printf 'gh %s\n' "$*" >> "$GH_STUB_RECORD"
fi

case "$1 ${2:-}" in
  "label list")
    # Output the existing labels per env var. Honor --json + -q like real gh.
    if [[ " $* " == *" --json name "* ]]; then
      _json="$(printf '%s\n' "${GH_STUB_LABEL_LIST:-}" | jq -R 'select(length>0) | {name: .}' | jq -s .)"
      _q_expr=""; _prev=""
      for _arg in "$@"; do
        if [[ "$_prev" == "-q" ]]; then _q_expr="$_arg"; break; fi
        _prev="$_arg"
      done
      if [[ -n "$_q_expr" ]]; then
        printf '%s\n' "$_json" | jq -r "$_q_expr"
      else
        printf '%s\n' "$_json"
      fi
    else
      printf '%s\n' "${GH_STUB_LABEL_LIST:-}"
    fi
    ;;
  "label create")
    if [[ "${GH_STUB_LABEL_CREATE_FAIL:-0}" == "1" ]]; then
      echo "label create failed" >&2
      exit 1
    fi
    exit 0
    ;;
  "issue create")
    echo "https://github.com/example/repo/issues/123"
    exit 0
    ;;
  *)
    echo "gh-stub: unhandled args: $*" >&2
    exit 99
    ;;
esac
```

Make executable: `chmod +x plugins/docs-audit/tests/fixtures/gh-stub.sh`

- [ ] **Step 2: Write the failing test for `ensure-label.sh`**

Create `plugins/docs-audit/tests/test-ensure-label.sh`:

```bash
#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
ENSURE="$PLUGIN_ROOT/scripts/ensure-label.sh"
STUB="$SCRIPT_DIR/fixtures/gh-stub.sh"

PASS=0
FAIL=0

setup_path() {
  local tmp; tmp=$(mktemp -d)
  ln -s "$STUB" "$tmp/gh"
  echo "$tmp"
}

# Scenario 1: label already exists → no create call
test_label_exists() {
  local pdir; pdir=$(setup_path)
  local rec; rec=$(mktemp)
  PATH="$pdir:$PATH" GH_STUB_LABEL_LIST="doc-audit"$'\n'"other" GH_STUB_RECORD="$rec" bash "$ENSURE" doc-audit
  if grep -q '^gh label create' "$rec"; then
    echo "  FAIL: label_exists: should not create when label exists"; FAIL=$((FAIL+1))
  else
    echo "  PASS: label_exists: no create call"; PASS=$((PASS+1))
  fi
  rm -rf "$pdir" "$rec"
}
echo "TEST: label exists → idempotent"
test_label_exists

# Scenario 2: label missing → create call
test_label_missing() {
  local pdir; pdir=$(setup_path)
  local rec; rec=$(mktemp)
  PATH="$pdir:$PATH" GH_STUB_LABEL_LIST="" GH_STUB_RECORD="$rec" bash "$ENSURE" doc-audit
  if grep -q '^gh label create.* doc-audit' "$rec"; then
    echo "  PASS: label_missing: create called"; PASS=$((PASS+1))
  else
    echo "  FAIL: label_missing: create not called"; FAIL=$((FAIL+1))
  fi
  rm -rf "$pdir" "$rec"
}
echo "TEST: label missing → creates"
test_label_missing

echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]] || exit 1
echo "All tests passed"
```

Make executable: `chmod +x plugins/docs-audit/tests/test-ensure-label.sh`

- [ ] **Step 3: Write the failing test for `create-issue-fallback.sh`**

Create `plugins/docs-audit/tests/test-create-issue-fallback.sh`:

```bash
#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
CREATE="$PLUGIN_ROOT/scripts/create-issue-fallback.sh"
STUB="$SCRIPT_DIR/fixtures/gh-stub.sh"

PASS=0
FAIL=0

# Scenario: passes label, title, body-file to gh
test_create_issue() {
  local tmp; tmp=$(mktemp -d)
  ln -s "$STUB" "$tmp/gh"
  local rec; rec=$(mktemp)
  local body; body=$(mktemp)
  echo "# audit body" > "$body"
  local url; url=$(PATH="$tmp:$PATH" GH_STUB_RECORD="$rec" bash "$CREATE" doc-audit "Audit Title" "$body")
  if [[ "$url" == "https://github.com/example/repo/issues/123" ]]; then
    echo "  PASS: returns issue URL"; PASS=$((PASS+1))
  else
    echo "  FAIL: did not return issue URL (got: $url)"; FAIL=$((FAIL+1))
  fi
  if grep -q 'gh issue create.*--label doc-audit.*--title Audit Title' "$rec"; then
    echo "  PASS: gh invoked with label and title"; PASS=$((PASS+1))
  else
    echo "  FAIL: gh args missing"; cat "$rec"; FAIL=$((FAIL+1))
  fi
  rm -rf "$tmp" "$rec" "$body"
}
echo "TEST: create-issue-fallback invokes gh correctly"
test_create_issue

echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]] || exit 1
echo "All tests passed"
```

Make executable: `chmod +x plugins/docs-audit/tests/test-create-issue-fallback.sh`

- [ ] **Step 4: Run tests to verify they fail**

Run: `bash plugins/docs-audit/tests/test-ensure-label.sh`
Expected: errors (script not yet present).
Run: `bash plugins/docs-audit/tests/test-create-issue-fallback.sh`
Expected: errors.

- [ ] **Step 5: Write `plugins/docs-audit/scripts/ensure-label.sh`**

```bash
#!/usr/bin/env bash
# ensure-label.sh — idempotent GitHub label creation via gh CLI.
# Usage: ensure-label.sh <label-name>
# (No MCP equivalent for label creation at time of writing; gh is required.)
set -euo pipefail

LABEL="${1:?usage: ensure-label.sh <label>}"

if gh label list --json name -q '.[].name' 2>/dev/null | grep -qx "$LABEL"; then
  exit 0
fi

gh label create "$LABEL" \
  --description "Output of docs-audit ralph-loop" \
  --color "BFD4F2"
```

Make executable: `chmod +x plugins/docs-audit/scripts/ensure-label.sh`

- [ ] **Step 6: Write `plugins/docs-audit/scripts/create-issue-fallback.sh`**

```bash
#!/usr/bin/env bash
# create-issue-fallback.sh — gh CLI fallback for issue creation.
# Used by the audit prompt when the GitHub MCP server is unavailable.
# Usage: create-issue-fallback.sh <label> <title> <body-file>
# Prints the issue URL to stdout on success.
set -euo pipefail

LABEL="${1:?usage: create-issue-fallback.sh <label> <title> <body-file>}"
TITLE="${2:?...}"
BODY_FILE="${3:?...}"

gh issue create \
  --label "$LABEL" \
  --title "$TITLE" \
  --body-file "$BODY_FILE"
```

Make executable: `chmod +x plugins/docs-audit/scripts/create-issue-fallback.sh`

- [ ] **Step 7: Run tests to verify they pass**

Run: `bash plugins/docs-audit/tests/test-ensure-label.sh`
Expected: "All tests passed"
Run: `bash plugins/docs-audit/tests/test-create-issue-fallback.sh`
Expected: "All tests passed"

- [ ] **Step 8: Commit**

```bash
git add plugins/docs-audit/scripts/ensure-label.sh plugins/docs-audit/scripts/create-issue-fallback.sh \
        plugins/docs-audit/tests/test-ensure-label.sh plugins/docs-audit/tests/test-create-issue-fallback.sh \
        plugins/docs-audit/tests/fixtures/gh-stub.sh
git commit -m "feat(docs-audit): add GitHub label/issue gh-CLI helpers + tests"
```

---

## Task 8: Audit Prompt Body

**Goal:** Write `references/audit-prompt.md` — the mode-agnostic iteration body that drives the audit. Used by SKILL.md in inline mode and as the `/ralph-loop` prompt body in ralph-loop mode.

**Files:**
- Create: `plugins/docs-audit/references/audit-prompt.md`

**Acceptance Criteria:**
- [ ] Document is structured into clear phases: (0) state setup, (1) parallel detection, (2) auto-fix, (3) convergence, (4) completion
- [ ] Each phase references the appropriate script (`iterate.sh`, `match-denylist.sh`, `ensure-label.sh`, `create-issue-fallback.sh`)
- [ ] Includes the per-sub-agent prompt template for each of the five categories
- [ ] Specifies the completion-promise tokens (`<promise>DOCS-AUDIT-COMPLETE</promise>`, `<promise>DOCS-AUDIT-TIMEOUT</promise>`)
- [ ] Specifies MCP-first GitHub access with gh CLI fallback
- [ ] No "TBD" or "TODO" placeholders

**Verify:** `! grep -E '\b(TBD|TODO|FIXME)\b' plugins/docs-audit/references/audit-prompt.md`

**Steps:**

- [ ] **Step 1: Write `plugins/docs-audit/references/audit-prompt.md`**

```markdown
# Docs Audit Iteration Body

You are running one iteration of the docs-audit convergence loop. This prompt is mode-agnostic: ralph-loop's Stop hook may re-feed it for additional iterations, or the SKILL.md may execute it once in inline mode. Either way, the per-iteration work is identical.

State on disk in `.docs-audit/state/run-<timestamp>/` is the source of truth. Resume from it on every entry.

## Phase 0 — State setup

Run:

```bash
eval "$(bash plugins/docs-audit/scripts/iterate.sh start)"
```

This sets `$RUN_DIR` and `$ITERATION` for the rest of the iteration. On the first call of a run, it creates the run directory, `iteration-1/`, and `run-meta.json`. On subsequent calls, it reuses the run directory and increments to the next iteration.

Read the merged config:

```bash
CONFIG=$(bash plugins/docs-audit/scripts/load-config.sh)
LABEL=$(echo "$CONFIG" | jq -r .label)
MAX_ITER=$(echo "$CONFIG" | jq -r .max_iterations)
LOOP_MODE=$(echo "$CONFIG" | jq -r .loop_mode)
```

## Phase 1 — Parallel detection

Dispatch five sub-agents concurrently using the Agent tool. Each writes findings to `$RUN_DIR/iteration-$ITERATION/<category>.jsonl` per the schema in `references/finding-schema.md`.

For each sub-agent below, use `subagent_type: "general-purpose"` (or a more specific type if available) and provide the prompt content shown.

### drift-agent

```
You are the drift-agent of the docs-audit loop. Verify factual claims in human-facing docs against actual code state.

Inputs: read the file tree, read each .md file under the audit scope (root README, plugins/*/README.md, settings.example.md, files under extra_audit_paths from .docs-audit.json).

For each doc, identify factual claims about code (file paths, command names, flag/option mentions, plugin counts, directory layout). Verify each claim against the code (use Read, Grep, ls). When a claim diverges from reality, emit a finding.

Schema (one JSON per line, append to <RUN_DIR>/iteration-<ITER>/drift.jsonl):
{"category":"drift", "severity":"high|medium|low", "files":[<path>], "description":"<plain-English>", "recommendation":"<specific>", "fix_class":"auto|flag-only", "auto_fix":{...} }

Classification rule: fix_class="flag-only" if the file matches the operational denylist (run plugins/docs-audit/scripts/match-denylist.sh on each path before classifying). Else "auto" if the fix is mechanical (rename a path, update a count, replace a command name).

Do not modify any files yourself. Output only the JSONL.

RUN_DIR=$RUN_DIR
ITERATION=$ITERATION
```

### coverage-agent

```
You are the coverage-agent of the docs-audit loop. Verify that every plugin component is mentioned in the expected human-facing docs.

For each plugin directory under plugins/:
  - List skills/<name>/ directories. Verify each is mentioned in the plugin's README.md.
  - List agents/*.md. Verify each is mentioned in README.md.
  - Read hooks/hooks.json (if present). Verify each declared hook is mentioned in README.md.
  - Read .claude-plugin/plugin.json. Verify keywords array reflects the skill domain.

Append findings to <RUN_DIR>/iteration-<ITER>/coverage.jsonl per the schema. Default fix_class is "auto" — these are mechanical README updates. Use match-denylist.sh to verify the target path is human-facing before classifying as auto.

Do not modify files. Output only JSONL.

RUN_DIR=$RUN_DIR
ITERATION=$ITERATION
```

### consistency-agent

```
You are the consistency-agent of the docs-audit loop. Verify cross-file invariants.

Checks:
  1. .claude-plugin/marketplace.json[].version == plugins/<name>/.claude-plugin/plugin.json.version (per plugin name)
  2. .claude-plugin/marketplace.json[].description == plugin.json.description
  3. For each plugins/<name>/skills/<skill-name>/SKILL.md: the description field references <skill-name> (or the prefixed form like <plugin>:<skill-name>)
  4. For each plugins/<name>/hooks/hooks.json: every script path under "command" or "hooks[].command" resolves to a real file under plugins/<name>/hooks/scripts/

Append findings to <RUN_DIR>/iteration-<ITER>/consistency.jsonl. Most of these are flag-only because the natural fix targets operational files (.claude-plugin/, SKILL.md, hooks.json). The exception: if the inconsistency can be resolved by editing a non-operational file, classify as auto.

Do not modify files. Output only JSONL.

RUN_DIR=$RUN_DIR
ITERATION=$ITERATION
```

### style-agent

```
You are the style-agent of the docs-audit loop. Run two passes:

Pass 1 — Custom linter:
  Read .docs-audit.json (or .local.json). If "custom_linter" is set, invoke it from the repo root. Each line of stdout becomes one finding (fix_class="flag-only" — linter output may target operational files). Use the linter line as the description; "See linter output for fix" as the recommendation.

Pass 2 — Generic checks (always run):
  - Broken intra-repo markdown links: scan all human-facing .md files for [text](relative/path.md) and verify each target exists. If a target was renamed (search for a file with similar name), recommend the rename. fix_class="auto" if the rename is unambiguous, "flag-only" otherwise.
  - Trailing whitespace on lines, mixed line endings (CRLF in a file with predominantly LF). fix_class="auto" — these are safe mechanical fixes.

Append findings to <RUN_DIR>/iteration-<ITER>/style.jsonl. Use match-denylist.sh on each path before classifying.

Do not modify files. Output only JSONL.

RUN_DIR=$RUN_DIR
ITERATION=$ITERATION
```

### plan-hygiene-agent

```
You are the plan-hygiene-agent of the docs-audit loop. Skip if no plan-style paths are configured.

Read .docs-audit.json. If extra_audit_paths contains "plans/" or "plans-workspace/" (or any path you identify as a planning area), proceed; otherwise write an empty file and exit.

For each plan-style markdown file:
  - If the doc claims a status of "in progress", "open", "TODO", or "pending", correlate against git state:
    * git log for relevant feature branches
    * Open PRs (gh pr list or via MCP)
    * Iteration log files (e.g., iteration-log.md) in the same directory
  - Flag mismatches: stated status diverges from reality.
  - For closed-out work (status should be "completed"): if the file is in a non-operational path, fix_class="auto" with an "append a Status: completed YYYY-MM-DD line"; never delete content.

Append findings to <RUN_DIR>/iteration-<ITER>/plan_hygiene.jsonl.

Do not modify files. Output only JSONL.

RUN_DIR=$RUN_DIR
ITERATION=$ITERATION
```

After all five sub-agents complete, merge their outputs:

```bash
cat $RUN_DIR/iteration-$ITERATION/*.jsonl > $RUN_DIR/iteration-$ITERATION/findings.jsonl 2>/dev/null || true
```

## Phase 2 — Auto-fix

```bash
APPLIED=$(bash plugins/docs-audit/scripts/iterate.sh apply-fixes "$RUN_DIR" "$ITERATION")
```

`iterate.sh apply-fixes` reads `findings.jsonl`, gates each `auto` finding through `match-denylist.sh` (defense-in-depth — even if a sub-agent misclassifies, an operational path is downgraded to flag-only), applies fixes per the `auto_fix.operation`, and commits per category.

## Phase 3 — Convergence check

Compute the iteration summary and check convergence:

```bash
TOTAL=$(wc -l < $RUN_DIR/iteration-$ITERATION/findings.jsonl 2>/dev/null || echo 0)
cat > $RUN_DIR/iteration-$ITERATION/summary.json <<JSON
{"findings_count": $TOTAL, "auto_fixed_count": $APPLIED}
JSON

STATUS=$(bash plugins/docs-audit/scripts/iterate.sh check-convergence "$RUN_DIR" "$ITERATION" "$MAX_ITER")
```

`STATUS` is one of: `CONTINUE`, `DONE`, `TIMEOUT`.

## Phase 4 — Completion or continue

If `STATUS == CONTINUE`:
- Inline mode: loop back to Phase 0 within the same skill execution.
- Ralph-loop mode: exit normally. Ralph-loop's Stop hook will re-feed this prompt for the next iteration.

If `STATUS == DONE` or `STATUS == TIMEOUT`:

1. Assemble the issue body from all iteration findings — group by category (drift, coverage, consistency, style, plan_hygiene), list flag-only findings as bullets with file:line and recommendation, and include an "Auto-fixed in this run" section listing the per-category commit SHAs (read via `git log --grep="freshness audit auto-fixes"`). Include a convergence table from each `iteration-N/summary.json`. Write the body to `$RUN_DIR/issue-body.md`.

2. Ensure the GitHub label exists:

   ```bash
   bash plugins/docs-audit/scripts/ensure-label.sh "$LABEL"
   ```

3. Create the GitHub issue. Prefer the GitHub MCP server; fall back to gh CLI:

   - First, attempt: `mcp__github__issue_write` with `method: "create"`, `owner` and `repo` resolved from `git remote get-url origin`, `title: "Docs Freshness Audit — <YYYY-MM-DD>"`, `body: <contents of issue-body.md>`, `labels: ["<LABEL>"]`.
   - On tool-not-available error, fall back to:

     ```bash
     bash plugins/docs-audit/scripts/create-issue-fallback.sh "$LABEL" "Docs Freshness Audit — $(date -u +%Y-%m-%d)" "$RUN_DIR/issue-body.md"
     ```

4. Clean up state:

   ```bash
   rm -rf "$RUN_DIR"
   ```

5. Emit the completion promise:
   - `STATUS == DONE` → output exactly `<promise>DOCS-AUDIT-COMPLETE</promise>` on its own line, then exit.
   - `STATUS == TIMEOUT` → output exactly `<promise>DOCS-AUDIT-TIMEOUT</promise>` on its own line, then exit.

In ralph-loop mode, emitting either promise releases the Stop hook and the session ends cleanly.
```

- [ ] **Step 2: Verify**

Run: `! grep -E '\b(TBD|TODO|FIXME)\b' plugins/docs-audit/references/audit-prompt.md`
Expected: no output (no placeholders).

Run: `grep -c '^### ' plugins/docs-audit/references/audit-prompt.md`
Expected: 5 (one per sub-agent).

- [ ] **Step 3: Commit**

```bash
git add plugins/docs-audit/references/audit-prompt.md
git commit -m "feat(docs-audit): add audit prompt body with 5 detection sub-agents"
```

---

## Task 9: SKILL.md Entry Point

**Goal:** Write the user-facing skill that loads config, ensures `.gitignore` entries are present, detects ralph-loop availability, and dispatches to the audit prompt body via the chosen execution path.

**Files:**
- Create: `plugins/docs-audit/skills/docs-audit/SKILL.md`

**Acceptance Criteria:**
- [ ] Frontmatter includes `name`, `description` (with trigger lead-in and not ending in "what"), `argument-hint` if applicable
- [ ] Body verifies marketplace structure, loads config, manages `.gitignore`, detects loop mode, dispatches
- [ ] `bash ci/lint-skills.sh` passes for this SKILL.md
- [ ] No placeholders or TBDs

**Verify:** `bash ci/lint-skills.sh plugins/docs-audit/` → passes for docs-audit skill

**Steps:**

- [ ] **Step 1: Write `plugins/docs-audit/skills/docs-audit/SKILL.md`**

```markdown
---
name: docs-audit
description: Use when the user asks to "run a docs audit", "check docs freshness", "audit plugin docs", "find stale documentation", or wants to scan a Claude Code plugin marketplace repo for doc drift, coverage gaps, or consistency issues. Runs a ralph-loop convergence audit that auto-fixes human-facing supporting docs and flags issues in operational files (SKILL.md, agents, hooks, references), then opens a single GitHub issue summarizing findings.
---

# docs-audit

You are running the docs-audit skill. The result of this skill is exactly one GitHub issue, labeled per config, summarizing what is and isn't fresh in the consuming repo's documentation.

## Step 1 — Verify environment

Confirm the consuming repo is a Claude Code plugin marketplace by checking for `.claude-plugin/marketplace.json`:

```bash
if [[ ! -f .claude-plugin/marketplace.json ]]; then
  echo "ERROR: docs-audit only operates on plugin marketplace repos. No .claude-plugin/marketplace.json found."
  exit 1
fi
```

## Step 2 — Load config

Use the helper script:

```bash
CONFIG=$(bash ${CLAUDE_PLUGIN_ROOT}/scripts/load-config.sh)
LOOP_MODE=$(echo "$CONFIG" | jq -r .loop_mode)
MAX_ITER=$(echo "$CONFIG" | jq -r .max_iterations)
```

If `load-config.sh` exits non-zero, surface the error and stop.

## Step 3 — Ensure .gitignore entries

Add `.docs-audit/` and `.docs-audit.local.json` to the consuming repo's root `.gitignore` if absent. Idempotent — only add lines that don't already match:

```bash
touch .gitignore
grep -qxF '.docs-audit/' .gitignore || echo '.docs-audit/' >> .gitignore
grep -qxF '.docs-audit.local.json' .gitignore || echo '.docs-audit.local.json' >> .gitignore
```

If either line was added, commit:

```bash
git add .gitignore
git diff --cached --quiet || git commit -m "chore: add docs-audit state to .gitignore"
```

## Step 4 — Detect loop mode

```bash
case "$LOOP_MODE" in
  ralph-loop)
    if [[ ! -d "$HOME/.claude/plugins/cache/claude-plugins-official/ralph-loop" ]]; then
      echo "ERROR: loop_mode is 'ralph-loop' but the ralph-loop plugin is not installed."
      exit 1
    fi
    EFFECTIVE_MODE="ralph-loop"
    ;;
  inline)
    EFFECTIVE_MODE="inline"
    ;;
  auto|*)
    if [[ -d "$HOME/.claude/plugins/cache/claude-plugins-official/ralph-loop" ]]; then
      EFFECTIVE_MODE="ralph-loop"
    else
      EFFECTIVE_MODE="inline"
    fi
    ;;
esac
```

## Step 5 — Dispatch

Read the audit prompt body:

```bash
PROMPT=$(cat ${CLAUDE_PLUGIN_ROOT}/references/audit-prompt.md)
```

If `EFFECTIVE_MODE == "ralph-loop"`, instruct the user (and yourself) to invoke the ralph-loop skill with the audit prompt as the body:

> Hand off to ralph-loop. Run:
>
> ```
> /ralph-loop "$PROMPT" --completion-promise "DOCS-AUDIT-COMPLETE" --max-iterations $MAX_ITER
> ```
>
> Note: ralph-loop also recognizes the `<promise>DOCS-AUDIT-TIMEOUT</promise>` form as completion.

If `EFFECTIVE_MODE == "inline"`, execute the audit prompt body directly in the current session: read `${CLAUDE_PLUGIN_ROOT}/references/audit-prompt.md` and follow its phases (0–4) iteratively, looping back to Phase 0 on `STATUS=CONTINUE` and breaking out on `DONE` or `TIMEOUT`. The completion-promise emission is omitted in inline mode (it is meaningful only to ralph-loop's Stop hook).

In either mode, the skill is finished when the GitHub issue has been created and the `.docs-audit/state/run-*/` directory has been cleaned up.
```

- [ ] **Step 2: Verify lint passes**

Run: `bash ci/lint-skills.sh plugins/docs-audit/`
Expected: passes (or, at minimum, no failures attributable to this SKILL.md). If lint requires a specific frontmatter field that the description above omits, add it without altering trigger semantics.

Run: `! grep -E '\b(TBD|TODO|FIXME)\b' plugins/docs-audit/skills/docs-audit/SKILL.md`
Expected: no output.

- [ ] **Step 3: Commit**

```bash
git add plugins/docs-audit/skills/docs-audit/SKILL.md
git commit -m "feat(docs-audit): add SKILL.md entry point with mode detection"
```

---

## Task 10: Test Driver and Smoke Test

**Goal:** Provide a top-level test runner that executes all unit tests and a smoke test that exercises `iterate.sh` end-to-end with mocked sub-agent outputs (no real LLM or GitHub calls).

**Files:**
- Create: `plugins/docs-audit/tests/run-all.sh`
- Create: `plugins/docs-audit/tests/test-smoke.sh`
- Create: `plugins/docs-audit/tests/fixtures/findings-iter1.jsonl`
- Create: `plugins/docs-audit/tests/fixtures/findings-iter2.jsonl`

**Acceptance Criteria:**
- [ ] `run-all.sh` runs every `test-*.sh` in the tests directory and reports pass/fail per file plus a total
- [ ] `test-smoke.sh` simulates a two-iteration run (iter1: findings + fixes, iter2: zero adds), then a third iteration (also zero adds) and verifies convergence emits `DONE`
- [ ] Smoke test verifies SKILL.md is never modified despite a fixture finding that targets it
- [ ] Smoke test does not require `gh` or any network

**Verify:** `bash plugins/docs-audit/tests/run-all.sh` → exit 0, all tests pass

**Steps:**

- [ ] **Step 1: Write `plugins/docs-audit/tests/run-all.sh`**

```bash
#!/usr/bin/env bash
# run-all.sh — discover and run every test-*.sh in this directory.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

PASSED=0
FAILED=0
FAILED_NAMES=()

for test in test-*.sh; do
  [[ -f "$test" ]] || continue
  echo "=== $test ==="
  if bash "$test"; then
    PASSED=$((PASSED + 1))
  else
    FAILED=$((FAILED + 1))
    FAILED_NAMES+=("$test")
  fi
  echo ""
done

echo "===================="
echo "Test files: $((PASSED + FAILED)) (passed: $PASSED, failed: $FAILED)"
if (( FAILED > 0 )); then
  echo "Failed:"
  printf '  - %s\n' "${FAILED_NAMES[@]}"
  exit 1
fi
echo "All test files passed."
```

Make executable: `chmod +x plugins/docs-audit/tests/run-all.sh`

- [ ] **Step 2: Write the smoke test**

Create `plugins/docs-audit/tests/test-smoke.sh`:

```bash
#!/usr/bin/env bash
# test-smoke.sh — end-to-end exercise of iterate.sh with mocked sub-agent output.
# Verifies: convergence emits DONE on two consecutive zero-add iterations,
# auto-fixes apply to human-facing files, denylist blocks SKILL.md modification.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
ITERATE="$PLUGIN_ROOT/scripts/iterate.sh"

PASS=0
FAIL=0

# Setup a fake marketplace
tmp=$(mktemp -d); trap "rm -rf '$tmp'" EXIT
cd "$tmp"
git init -q
git config user.email "smoke@example.com"
git config user.name "Smoke"
mkdir -p .claude-plugin plugins/foo/skills/bar plugins/foo/.claude-plugin
echo '{"name":"smoke","plugins":[{"name":"foo","source":"./plugins/foo","version":"0.1.0"}]}' > .claude-plugin/marketplace.json
echo '{"name":"foo","version":"0.1.0","description":"x","author":{"name":"a","email":"b"}}' > plugins/foo/.claude-plugin/plugin.json
echo "# Plugin Foo" > plugins/foo/README.md
echo "---" > plugins/foo/skills/bar/SKILL.md
echo "name: bar" >> plugins/foo/skills/bar/SKILL.md
echo "description: ..." >> plugins/foo/skills/bar/SKILL.md
echo "---" >> plugins/foo/skills/bar/SKILL.md
git add -A && git commit -q -m "init"

# Iteration 1: one auto-fixable, one operational (must be filtered)
eval "$(bash "$ITERATE" start)"
cat > "$RUN_DIR/iteration-$ITERATION/findings.jsonl" <<'JSONL'
{"category":"coverage","severity":"low","files":["plugins/foo/README.md"],"description":"missing skill","recommendation":"add bullet","fix_class":"auto","auto_fix":{"operation":"append","path":"plugins/foo/README.md","diff":"\n- bar — does things\n"}}
{"category":"drift","severity":"low","files":["plugins/foo/skills/bar/SKILL.md"],"description":"stale","recommendation":"update","fix_class":"auto","auto_fix":{"operation":"append","path":"plugins/foo/skills/bar/SKILL.md","diff":"\n# extra content\n"}}
JSONL
APPLIED=$(bash "$ITERATE" apply-fixes "$RUN_DIR" "$ITERATION")
TOTAL=$(wc -l < "$RUN_DIR/iteration-$ITERATION/findings.jsonl")
echo "{\"findings_count\":$TOTAL,\"auto_fixed_count\":$APPLIED}" > "$RUN_DIR/iteration-$ITERATION/summary.json"
STATUS=$(bash "$ITERATE" check-convergence "$RUN_DIR" "$ITERATION" 10)

# Verify exactly one fix applied (the SKILL.md one was filtered)
if [[ "$APPLIED" == "1" ]]; then
  echo "  PASS: iter1 applied=1 (SKILL.md filtered)"; PASS=$((PASS+1))
else
  echo "  FAIL: iter1 applied=$APPLIED (expected 1)"; FAIL=$((FAIL+1))
fi
if grep -q "bar — does things" plugins/foo/README.md; then
  echo "  PASS: iter1 README.md was updated"; PASS=$((PASS+1))
else
  echo "  FAIL: iter1 README.md not updated"; FAIL=$((FAIL+1))
fi
if grep -q "# extra content" plugins/foo/skills/bar/SKILL.md; then
  echo "  FAIL: iter1 SKILL.md was modified — DENYLIST FAILED"; FAIL=$((FAIL+1))
else
  echo "  PASS: iter1 SKILL.md was NOT modified"; PASS=$((PASS+1))
fi
if [[ "$STATUS" == "CONTINUE" ]]; then
  echo "  PASS: iter1 status=CONTINUE"; PASS=$((PASS+1))
else
  echo "  FAIL: iter1 status=$STATUS"; FAIL=$((FAIL+1))
fi

# Iteration 2: zero findings, zero fixes
eval "$(bash "$ITERATE" start)"
: > "$RUN_DIR/iteration-$ITERATION/findings.jsonl"
APPLIED=$(bash "$ITERATE" apply-fixes "$RUN_DIR" "$ITERATION")
echo "{\"findings_count\":0,\"auto_fixed_count\":0}" > "$RUN_DIR/iteration-$ITERATION/summary.json"
STATUS=$(bash "$ITERATE" check-convergence "$RUN_DIR" "$ITERATION" 10)
if [[ "$STATUS" == "CONTINUE" ]]; then
  echo "  PASS: iter2 first zero → CONTINUE"; PASS=$((PASS+1))
else
  echo "  FAIL: iter2 status=$STATUS (expected CONTINUE, streak=1)"; FAIL=$((FAIL+1))
fi

# Iteration 3: zero again → DONE
eval "$(bash "$ITERATE" start)"
: > "$RUN_DIR/iteration-$ITERATION/findings.jsonl"
APPLIED=$(bash "$ITERATE" apply-fixes "$RUN_DIR" "$ITERATION")
echo "{\"findings_count\":0,\"auto_fixed_count\":0}" > "$RUN_DIR/iteration-$ITERATION/summary.json"
STATUS=$(bash "$ITERATE" check-convergence "$RUN_DIR" "$ITERATION" 10)
if [[ "$STATUS" == "DONE" ]]; then
  echo "  PASS: iter3 second zero → DONE"; PASS=$((PASS+1))
else
  echo "  FAIL: iter3 status=$STATUS (expected DONE, streak=2)"; FAIL=$((FAIL+1))
fi

echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]] || exit 1
echo "All tests passed"
```

Make executable: `chmod +x plugins/docs-audit/tests/test-smoke.sh`

- [ ] **Step 3: Run all tests**

Run: `bash plugins/docs-audit/tests/run-all.sh`
Expected: every test file passes; final line "All test files passed."

- [ ] **Step 4: Commit**

```bash
git add plugins/docs-audit/tests/run-all.sh plugins/docs-audit/tests/test-smoke.sh
git commit -m "feat(docs-audit): add test runner and end-to-end smoke test"
```

---

## Task 11: Plugin README and CI Integration

**Goal:** Write the user-facing README documenting installation, configuration, usage, and dependencies. Wire the plugin's tests into the top-level Makefile so they run in CI.

**Files:**
- Create: `plugins/docs-audit/README.md`
- Modify: `Makefile` (add a `docs-audit-test` target and include in default test run)

**Acceptance Criteria:**
- [ ] README documents: what the plugin does, installation, configuration (link to `settings.example.md`), usage in inline and ralph-loop modes, the soft dependency on ralph-loop, the GitHub MCP integration with gh fallback
- [ ] Makefile has a `docs-audit-test` target that runs `plugins/docs-audit/tests/run-all.sh` from the repo root
- [ ] If a top-level test aggregator target exists (e.g., `test`), `docs-audit-test` is included
- [ ] No placeholders

**Verify:** `make docs-audit-test` → all tests pass

**Steps:**

- [ ] **Step 1: Write `plugins/docs-audit/README.md`**

```markdown
# docs-audit

Ralph-loop convergence audit for Claude Code plugin marketplace repositories. Detects doc drift, coverage gaps, cross-file inconsistency, style violations, and plan-hygiene issues. Auto-fixes human-facing supporting docs (READMEs, plans). Flags issues in operationally-loaded files (SKILL.md, agents, hooks, references, manifests, CLAUDE.md) for human review. Emits one fresh GitHub issue per run, tagged with a dedicated label.

## What it does

- Scans the consuming marketplace repo across five categories (drift, coverage, consistency, style, plan-hygiene)
- Auto-fixes mechanical issues in human-facing docs only — operational files are read-only
- Iterates until convergence (two consecutive zero-add iterations) or hits the configured max
- Posts a single GitHub issue summarizing findings, with auto-fix commit SHAs and per-finding recommendations

## Installation

Install via the marketplace this plugin ships in:

```
/plugin marketplace add logikone
/plugin install docs-audit@logikone
```

ralph-loop is a *recommended* dependency. With it installed, docs-audit hands iteration control to ralph-loop's session-level Stop hook for robustness against premature exits. Without it, the audit runs inline in a single skill execution.

```
/plugin install ralph-loop@claude-plugins-official
```

## Configuration

Place configuration files in your *consuming* repo's root:

- `.docs-audit.json` — shared, committed, team-wide
- `.docs-audit.local.json` — gitignored, per-developer overrides

See `settings.example.md` for the full schema. The plugin works with no config (all defaults).

For *this* marketplace repo's `.docs-audit.json`:

```json
{
  "extra_audit_paths": ["plans/", "plans-workspace/", "ci/"],
  "custom_linter": "ci/lint-skills.sh"
}
```

## Usage

Invoke from a marketplace repo:

```
/docs-audit
```

The skill detects whether ralph-loop is installed and dispatches accordingly. With ralph-loop: the audit runs as a ralph-loop body and converges across iterations. Without: the audit runs inline in a single skill execution.

When the audit completes, it opens a GitHub issue labeled `doc-audit` (configurable) summarizing the findings. The label is created automatically on first run if absent.

## GitHub access

Issue creation prefers the GitHub MCP server (`mcp__github__issue_write`) when available, falling back transparently to the `gh` CLI. Label management always uses `gh` (no MCP equivalent at present).

## Read-only paths (operational denylist)

The audit will never modify any file matching:

- `**/SKILL.md`
- `**/agents/**/*.md`
- `**/hooks/**`
- `**/references/**`
- `**/.claude-plugin/**`
- `.claude-plugin/**`
- `**/CLAUDE.md`

These files are loaded by Claude Code at runtime; mistakes here change behavior. Issues in these files are reported as `flag-only` — the audit recommends a fix but never writes to the file.

## State

The audit creates `.docs-audit/state/run-<timestamp>/` for per-run state. The skill adds `.docs-audit/` and `.docs-audit.local.json` to your repo's `.gitignore` on first run. State is cleaned up automatically after a successful run; failed/interrupted runs leave state on disk for debugging.

## Tests

```
bash plugins/docs-audit/tests/run-all.sh
```

Or via the top-level Makefile:

```
make docs-audit-test
```

## Spec

See `docs/specs/2026-05-01-docs-audit-design.md` for the full design.
```

- [ ] **Step 2: Inspect existing Makefile**

Run: `cat Makefile`
Note the existing targets and the help text section. Plan to add `docs-audit-test` near related test targets.

- [ ] **Step 3: Add Makefile target**

Append to `Makefile` (after existing test targets, before any phony declarations at the bottom — adjust placement to match existing style):

```makefile
.PHONY: docs-audit-test
docs-audit-test: ## Run docs-audit plugin unit + smoke tests
	@bash plugins/docs-audit/tests/run-all.sh
```

If a `test` aggregator target exists, add `docs-audit-test` to its prerequisites:

```makefile
test: lint-skills-test trigger-eval-test discipline-test docs-audit-test
```

(Use the actual existing prerequisites; do not invent target names. If no `test` aggregator exists, leave `docs-audit-test` standalone.)

- [ ] **Step 4: Verify**

Run: `make docs-audit-test`
Expected: "All test files passed."

If `make` is not available or the Makefile pattern differs significantly from existing targets, fall back to verifying via `bash plugins/docs-audit/tests/run-all.sh` directly and skip the Makefile change with a note in the commit message.

- [ ] **Step 5: Commit**

```bash
git add plugins/docs-audit/README.md Makefile
git commit -m "feat(docs-audit): add plugin README and Makefile test target"
```

---

## Final Verification

After all tasks complete, run:

- [ ] `bash ci/validate-plugins.sh` → all plugins valid
- [ ] `bash ci/lint-skills.sh plugins/docs-audit/` → SKILL.md passes lint
- [ ] `bash plugins/docs-audit/tests/run-all.sh` → all tests pass
- [ ] `git log --oneline feat/docs-audit-spec..HEAD` → 11 task-aligned commits

Open a PR from the implementation branch back to `main`. Spec and implementation should land together (or implementation can land on top of the merged spec).
