# jira-workflow Multi-Project Support Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let the jira-workflow plugin track multiple Jira projects in one repo instead of exactly one.

**Architecture:** Replace the single `jira_project` config string with a `jira_projects` array + `default_project`, with a transparent migration path for existing configs. Skills that already have an issue key infer the project from its prefix; skills without one accept an optional project argument and fall back to `default_project`. The `.jira-workflow.cache.json` transitions/story-points-field cache gets a new outer `<project>` key (Jira scopes both per-project), and gains a top-level `cloud_id` cached once. Hooks build their issue-key regex from the full project list instead of one value.

**Tech Stack:** Bash (hooks), Markdown/YAML frontmatter (skills, agents — these are Claude Code instruction files, not executable code; "testing" them means precise, verifiable text edits plus a structural/CI validation pass, not unit tests), `jq`, the `claude.ai Atlassian` MCP tools.

**Spec:** `docs/superpowers/specs/2026-08-17-jira-workflow-multi-project-design.md`

## Global Constraints

- `jira_projects` (array, min length 1) + `default_project` (must be a member of `jira_projects`) replace `jira_project` (string). Existing configs with only `jira_project` must keep working (legacy fallback: treat as a single-entry `jira_projects` list) until the user migrates via `jira-setup`.
- `agile_stance`, `points_scale`, `sprint_auto_add` stay repo-wide — no per-project override (explicit non-goal).
- Skills with an explicit issue key never gain a project argument — the key's prefix is the project.
- Skills without a key (`jira-create`, `jira-find`, `jira-groom`, `jira-sprint`, `jira-sprint-plan`, `jira-sprint-review`) accept an optional project-key argument; default to `default_project`; reject a project not in `jira_projects`.
- Cache keys (`transitions`, `story_points_field`) are re-keyed as `<project> → <issueType> → ...` (was `<issueType> → ...`).
- One `cloud_id` per repo config, cached at the cache file's top level.
- Every markdown edit in this plan preserves: YAML frontmatter (`name`, `description` trigger phrases, `argument-hint`, `allowed-tools`/`tools`), all other code blocks/tables/cross-references not explicitly touched, and STE style (active voice, imperative, short sentences — this repo already passed an STE compaction pass; don't regress it).

---

### Task 1: `load-config.sh` — multi-project export with legacy fallback

**Files:**
- Modify: `plugins/jira-workflow/hooks/scripts/load-config.sh:29`
- Test: `plugins/jira-workflow/hooks/scripts/tests/load-config-test.sh` (new)

**Interfaces:**
- Produces: `JIRA_PROJECTS` (space-separated string, e.g. `"WEB API MOBILE"`), `JIRA_DEFAULT_PROJECT` (string, e.g. `"WEB"`). Both exported by `_jw_load`, consumed by Task 2's hook scripts and by `jw_key_pattern` (a new helper this task also adds).
- Consumes: nothing new — same `shared_json`/`local_json` variables already built in `_jw_load`.

- [ ] **Step 1: Write the failing tests**

Create `plugins/jira-workflow/hooks/scripts/tests/load-config-test.sh`:

```bash
#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

PASS=0
FAIL=0

assert_eq() {
  local expected="$1" actual="$2" desc="$3"
  if [[ "$actual" == "$expected" ]]; then
    echo "PASS: $desc"; ((PASS++)) || true
  else
    echo "FAIL: $desc (expected '$expected', got '$actual')"; ((FAIL++)) || true
  fi
}

# Run load-config.sh in a fresh tmpdir with the given .jira-workflow.json
# content, then print the given variable name so the caller can capture it.
run_with_config() {
  local json="$1" var="$2"
  local tmpdir
  tmpdir=$(mktemp -d)
  printf '%s' "$json" > "$tmpdir/.jira-workflow.json"
  (
    cd "$tmpdir" || exit 1
    CLAUDE_PROJECT_DIR="$tmpdir" bash -c "
      source '$SCRIPTS_DIR/load-config.sh'
      printf '%s' \"\${$var:-}\"
    "
  )
  rm -rf "$tmpdir"
}

# --- New schema: jira_projects + default_project ---
out=$(run_with_config '{"jira_projects": ["WEB", "API"], "default_project": "WEB"}' JIRA_PROJECTS)
assert_eq "WEB API" "$out" "JIRA_PROJECTS exports the configured list (new schema)"

out=$(run_with_config '{"jira_projects": ["WEB", "API"], "default_project": "API"}' JIRA_DEFAULT_PROJECT)
assert_eq "API" "$out" "JIRA_DEFAULT_PROJECT exports the configured default (new schema)"

# --- Legacy schema: single jira_project string, no jira_projects ---
out=$(run_with_config '{"jira_project": "MYPROJ"}' JIRA_PROJECTS)
assert_eq "MYPROJ" "$out" "JIRA_PROJECTS falls back to a single-entry list from legacy jira_project"

out=$(run_with_config '{"jira_project": "MYPROJ"}' JIRA_DEFAULT_PROJECT)
assert_eq "MYPROJ" "$out" "JIRA_DEFAULT_PROJECT falls back to the legacy jira_project value"

# --- No config at all ---
out=$(run_with_config '{}' JIRA_PROJECTS)
assert_eq "MYPROJ" "$out" "JIRA_PROJECTS falls back to the MYPROJ placeholder when unset"

out=$(run_with_config '{}' JIRA_DEFAULT_PROJECT)
assert_eq "MYPROJ" "$out" "JIRA_DEFAULT_PROJECT falls back to the MYPROJ placeholder when unset"

echo
echo "Results: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
```

- [ ] **Step 2: Run the test file to verify it fails**

Run: `bash plugins/jira-workflow/hooks/scripts/tests/load-config-test.sh`
Expected: FAIL — `JIRA_PROJECTS`/`JIRA_DEFAULT_PROJECT` don't exist yet, so every `assert_eq` compares against an empty string.

- [ ] **Step 3: Implement the minimal change**

In `plugins/jira-workflow/hooks/scripts/load-config.sh`, replace:

```bash
  # Project-wide settings — local config cannot override these
  JIRA_PROJECT=$(printf '%s' "$shared_json"    | jq -r '.jira_project    // "MYPROJ"')
  JIRA_STANCE=$(printf '%s' "$shared_json"     | jq -r '.agile_stance    // "pragmatic"')
  JIRA_POINTS=$(printf '%s' "$shared_json"     | jq -r '.points_scale    // "tshirt"')
  JIRA_SPRINT_AUTO=$(printf '%s' "$shared_json"| jq -r '.sprint_auto_add // false')
```

with:

```bash
  # Project-wide settings — local config cannot override these
  # jira_projects (new schema) wins if present; jira_project (legacy, single
  # project) is the fallback so existing configs keep working unmigrated.
  JIRA_PROJECTS=$(
    printf '%s' "$shared_json" | jq -r '
      if (.jira_projects // empty) != empty then
        .jira_projects | join(" ")
      elif (.jira_project // empty) != empty then
        .jira_project
      else
        "MYPROJ"
      end
    '
  )
  JIRA_DEFAULT_PROJECT=$(
    printf '%s' "$shared_json" | jq -r '
      if (.default_project // empty) != empty then
        .default_project
      elif (.jira_project // empty) != empty then
        .jira_project
      elif (.jira_projects // empty) != empty then
        .jira_projects[0]
      else
        "MYPROJ"
      end
    '
  )
  JIRA_STANCE=$(printf '%s' "$shared_json"     | jq -r '.agile_stance    // "pragmatic"')
  JIRA_POINTS=$(printf '%s' "$shared_json"     | jq -r '.points_scale    // "tshirt"')
  JIRA_SPRINT_AUTO=$(printf '%s' "$shared_json"| jq -r '.sprint_auto_add // false')
```

And replace the `export` line:

```bash
  export JIRA_PROJECT JIRA_STANCE JIRA_POINTS JIRA_SPRINT_AUTO JIRA_USER_PREFIX JIRA_BRANCH_EXCLUDES
```

with:

```bash
  export JIRA_PROJECTS JIRA_DEFAULT_PROJECT JIRA_STANCE JIRA_POINTS JIRA_SPRINT_AUTO JIRA_USER_PREFIX JIRA_BRANCH_EXCLUDES
```

Add a new helper function (near `jw_branch_excluded`, before the closing `_jw_load` call at the bottom):

```bash
# Returns a regex alternation of all configured project keys, e.g.
# "(WEB|API|MOBILE)-[0-9]+". Used by hooks to detect any configured
# project's issue key in a branch name or commit trailer.
jw_key_pattern() {
  local alternation
  alternation=$(echo "$JIRA_PROJECTS" | tr ' ' '|')
  printf '(%s)-[0-9]+' "$alternation"
}
```

- [ ] **Step 4: Run the test file to verify it passes**

Run: `bash plugins/jira-workflow/hooks/scripts/tests/load-config-test.sh`
Expected: `Results: 6 passed, 0 failed`

- [ ] **Step 5: Commit**

```bash
git add plugins/jira-workflow/hooks/scripts/load-config.sh plugins/jira-workflow/hooks/scripts/tests/load-config-test.sh
git commit -m "feat(jira-workflow): export JIRA_PROJECTS/JIRA_DEFAULT_PROJECT with legacy fallback"
```

---

### Task 2: Hook scripts — multi-project key-pattern detection

**Files:**
- Modify: `plugins/jira-workflow/hooks/scripts/branch-detector.sh`
- Modify: `plugins/jira-workflow/hooks/scripts/commit-validator.sh`
- Modify: `plugins/jira-workflow/hooks/scripts/context-monitor.sh`
- Modify: `plugins/jira-workflow/hooks/scripts/session-start.sh`
- Test: `plugins/jira-workflow/hooks/scripts/tests/key-pattern-test.sh` (new)

**Interfaces:**
- Consumes: `JIRA_PROJECTS`, `JIRA_DEFAULT_PROJECT`, `jw_key_pattern()` from Task 1.
- Produces: no new interface — same script behaviors, now project-list-aware.

- [ ] **Step 1: Write the failing test**

Create `plugins/jira-workflow/hooks/scripts/tests/key-pattern-test.sh`:

```bash
#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

PASS=0
FAIL=0

assert_eq() {
  local expected="$1" actual="$2" desc="$3"
  if [[ "$actual" == "$expected" ]]; then
    echo "PASS: $desc"; ((PASS++)) || true
  else
    echo "FAIL: $desc (expected '$expected', got '$actual')"; ((FAIL++)) || true
  fi
}

run_in_config() {
  local json="$1" cmd="$2"
  local tmpdir
  tmpdir=$(mktemp -d)
  printf '%s' "$json" > "$tmpdir/.jira-workflow.json"
  (
    cd "$tmpdir" || exit 1
    CLAUDE_PROJECT_DIR="$tmpdir" bash -c "
      source '$SCRIPTS_DIR/load-config.sh'
      $cmd
    "
  )
  rm -rf "$tmpdir"
}

# jw_key_pattern builds the right alternation for multiple projects
out=$(run_in_config '{"jira_projects": ["WEB", "API"], "default_project": "WEB"}' 'jw_key_pattern')
assert_eq "(WEB|API)-[0-9]+" "$out" "jw_key_pattern alternates all configured projects"

# The pattern matches an issue key from any configured project
out=$(run_in_config '{"jira_projects": ["WEB", "API"], "default_project": "WEB"}' \
  'echo "feature/API-42-fix-thing" | grep -oE "$(jw_key_pattern)"')
assert_eq "API-42" "$out" "key pattern matches a non-default project's issue key in a branch name"

out=$(run_in_config '{"jira_projects": ["WEB", "API"], "default_project": "WEB"}' \
  'echo "feature/WEB-7-fix-thing" | grep -oE "$(jw_key_pattern)"')
assert_eq "WEB-7" "$out" "key pattern matches the default project's issue key in a branch name"

# Legacy single-project config still works
out=$(run_in_config '{"jira_project": "MYPROJ"}' \
  'echo "MYPROJ-99-fix" | grep -oE "$(jw_key_pattern)"')
assert_eq "MYPROJ-99" "$out" "key pattern still matches under legacy single-project config"

echo
echo "Results: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
```

- [ ] **Step 2: Run the test file to verify it fails**

Run: `bash plugins/jira-workflow/hooks/scripts/tests/key-pattern-test.sh`
Expected: FAIL — `jw_key_pattern` doesn't exist until Task 1 lands (if Task 1 is already committed, this instead fails because the hook scripts themselves aren't calling it yet — but this test only exercises `load-config.sh`, so it should actually PASS already once Task 1 is done. Run it anyway to confirm before touching the 4 hook scripts, then proceed to Step 3 regardless).

- [ ] **Step 3: Update each hook script**

In `plugins/jira-workflow/hooks/scripts/branch-detector.sh`, replace:

```bash
# Extract project key from branch name using the configured project prefix
key_pattern="${JIRA_PROJECT}-[0-9]+"
issue_key=$(echo "$new_branch" | grep -oE "$key_pattern" | head -1 || echo "")

if [ -n "$issue_key" ]; then
  msg="Branch created: ${new_branch}. Jira issue ${issue_key} identified from branch name. Run /jira-workflow:jira-start ${issue_key} to verify quality, check sprint placement, and transition to In Progress."
else
  msg="Branch created: ${new_branch}. No ${JIRA_PROJECT} key found in branch name. Run /jira-workflow:jira-find to associate this work with a Jira issue, or rename the branch to include one (e.g. user/${JIRA_PROJECT}-1234-short-description)."
fi
```

with:

```bash
# Extract a project key from the branch name using any configured project's prefix
key_pattern="$(jw_key_pattern)"
issue_key=$(echo "$new_branch" | grep -oE "$key_pattern" | head -1 || echo "")

if [ -n "$issue_key" ]; then
  msg="Branch created: ${new_branch}. Jira issue ${issue_key} identified from branch name. Run /jira-workflow:jira-start ${issue_key} to verify quality, check sprint placement, and transition to In Progress."
else
  msg="Branch created: ${new_branch}. No Jira key found in branch name. Run /jira-workflow:jira-find to associate this work with a Jira issue, or rename the branch to include one (e.g. user/${JIRA_DEFAULT_PROJECT}-1234-short-description)."
fi
```

In `plugins/jira-workflow/hooks/scripts/commit-validator.sh`, replace:

```bash
key_pattern="${JIRA_PROJECT}-[0-9]+"
```

with:

```bash
key_pattern="$(jw_key_pattern)"
```

and replace:

```bash
  suggestion="Add a Jira-Issue: ${JIRA_PROJECT}-XXXX trailer — run /jira-workflow:jira-find if you need to identify the issue."
```

with:

```bash
  suggestion="Add a Jira-Issue: ${JIRA_DEFAULT_PROJECT}-XXXX trailer — run /jira-workflow:jira-find if you need to identify the issue."
```

In `plugins/jira-workflow/hooks/scripts/context-monitor.sh`, replace:

```bash
key_pattern="${JIRA_PROJECT}-[0-9]+"
```

with:

```bash
key_pattern="$(jw_key_pattern)"
```

and replace:

```bash
Branch: ${branch:-none} | ${JIRA_PROJECT} ${jira_status}

State changed since session start. If a ${JIRA_PROJECT} key is now detected and
```

with:

```bash
Branch: ${branch:-none} | ${jira_status}

State changed since session start. If a Jira key is now detected and
```

In `plugins/jira-workflow/hooks/scripts/session-start.sh`, replace:

```bash
key_pattern="${JIRA_PROJECT}-[0-9]+"
```

with:

```bash
key_pattern="$(jw_key_pattern)"
```

and replace:

```bash
  jira_status="${JIRA_PROJECT} key in branch: ${issue_in_branch}"
```

with:

```bash
  jira_status="Jira key in branch: ${issue_in_branch}"
```

and replace:

```bash
  jira_status="${JIRA_PROJECT} keys in commits: ${commit_keys}"
```

with:

```bash
  jira_status="Jira keys in commits: ${commit_keys}"
```

and replace:

```bash
  jira_status="No ${JIRA_PROJECT} key detected"
```

with:

```bash
  jira_status="No Jira key detected"
```

and replace:

```bash
  - I have the key (they type ${JIRA_PROJECT}-XXXX)
```

with:

```bash
  - I have the key (they type ${JIRA_DEFAULT_PROJECT}-XXXX)
```

and replace:

```bash
If a ${JIRA_PROJECT} key is already known, note it passively and do not ask again.
```

with:

```bash
If a Jira key is already known, note it passively and do not ask again.
```

- [ ] **Step 4: Run the test file to verify it passes**

Run: `bash plugins/jira-workflow/hooks/scripts/tests/key-pattern-test.sh`
Expected: `Results: 4 passed, 0 failed`

Also manually smoke-test one real hook end-to-end:

```bash
tmpdir=$(mktemp -d) && cd "$tmpdir" && git init -q
printf '{"jira_projects": ["WEB", "API"], "default_project": "WEB"}' > .jira-workflow.json
git checkout -q -b "feature/API-42-fix-thing"
echo '{"tool_name":"Bash","tool_input":{"command":"git checkout -b feature/API-42-fix-thing"},"tool_result":""}' \
  | CLAUDE_PROJECT_DIR="$tmpdir" bash /Users/dev/Source-Personal/claude-plugins/plugins/jira-workflow/hooks/scripts/branch-detector.sh
cd - && rm -rf "$tmpdir"
```

Expected: JSON hook output whose message mentions `API-42` (not `WEB-42` or an error).

- [ ] **Step 5: Commit**

```bash
git add plugins/jira-workflow/hooks/scripts/branch-detector.sh plugins/jira-workflow/hooks/scripts/commit-validator.sh plugins/jira-workflow/hooks/scripts/context-monitor.sh plugins/jira-workflow/hooks/scripts/session-start.sh plugins/jira-workflow/hooks/scripts/tests/key-pattern-test.sh
git commit -m "feat(jira-workflow): detect issue keys from any configured project in hooks"
```

---

### Task 3: `jira-setup` — config schema, migration, cache re-keying, cloud_id

**Files:**
- Modify: `plugins/jira-workflow/skills/jira-setup/SKILL.md`

**Interfaces:**
- Produces: the `jira_projects`/`default_project` config shape and the re-keyed cache shape that every later task in this plan reads/writes.
- Consumes: nothing from earlier tasks (markdown, not shell).

No automated test is possible for this task (it's an LLM-executed instruction file, not code). Verification is a careful read-through against the spec plus the structural checks in Task 9.

- [ ] **Step 1: Replace the `jira_project` field with `jira_projects` + `default_project` (Interactive Mode, Step 3)**

In `plugins/jira-workflow/skills/jira-setup/SKILL.md`, replace:

```markdown
**`jira_project`** (required)

> Your Jira project key — the uppercase prefix on all your issues (e.g. `MYPROJ`, `ACME`,
> `PLAT`).
>
> Current value: `[value, or none if new]`

Accept free-text input. Re-prompt if the user leaves this required field empty.
```

with:

```markdown
**`jira_projects`** (required)

> The Jira project keys this repo tracks — the uppercase prefix on each project's issues
> (e.g. `WEB`, `API`, `MOBILE`). Most repos need just one; list more if this repo tracks
> work across multiple Jira projects.
>
> Current value: `[comma-separated list, or none if new]`

Accept free-text input, comma-separated (e.g. `WEB, API`). Re-prompt if the user leaves
this required field empty. Normalize to uppercase and strip whitespace around each entry.

---

**`default_project`** (required)

> Which configured project to use when a skill needs one and none is given explicitly
> (creating an issue, searching, grooming the backlog, sprint planning). Must be one of
> the `jira_projects` you just set.
>
> Current value: `[value, or the first entry in jira_projects if new]`
>
> `[1] [project 1]  [2] [project 2]  ...` (one option per entry in `jira_projects`)

If only one project is configured, skip this picker and set `default_project` to that
project automatically — report this in the confirmation summary.
```

- [ ] **Step 2: Add legacy-config migration (new subsection before Step 2 — "Choose Configuration Mode")**

In `plugins/jira-workflow/skills/jira-setup/SKILL.md`, replace:

```markdown
If a file exists, read its current values with the Read tool. Use those values as
pre-selected defaults in all pickers.

## Step 2 — Choose Configuration Mode
```

with:

```markdown
If a file exists, read its current values with the Read tool. Use those values as
pre-selected defaults in all pickers.

### Legacy Config Migration

If the shared config has `jira_project` (a single string) but no `jira_projects` (the
new list field), it predates multi-project support. Offer to migrate:

```
Found a single-project config (jira_project: "[value]").
Multi-project support needs jira_projects (a list) and default_project.

[1] Migrate now — jira_projects: ["[value]"], default_project: "[value]"
[2] Migrate and add more projects now
[3] Skip (keep using the legacy field for now)
```

- **[1]:** set `jira_projects` to a single-entry list containing the old value, and
  `default_project` to that same value. Drop `jira_project` when you write the file.
- **[2]:** same as [1], then immediately run the `jira_projects` picker from Step 3 below
  so the user can add more projects before moving on.
- **[3]:** skip migration entirely. Do not write `jira_projects` or `default_project` —
  leave `jira_project` as the only project field. Every later step in this skill must
  still work against a `jira_project`-only file (treat it as an implicit single-entry
  `jira_projects` list wherever this skill reads project config for its own logic, e.g.
  the cache seed pass in Step 5).

## Step 2 — Choose Configuration Mode
```

- [ ] **Step 3: Update the confirmation summary and table mode (Step 3, end of Interactive/Table Mode)**

Replace:

```markdown
```
Ready to write .jira-workflow.json:

  jira_project:    [value]
  agile_stance:    [value]
  points_scale:    [value]
  sprint_auto_add: [value]
  branch_excludes: [comma-separated list]
  github_repo:     [value or (none)]

[1] Save  [2] Go back and edit
```
```

with:

```markdown
```
Ready to write .jira-workflow.json:

  jira_projects:   [comma-separated list]
  default_project: [value]
  agile_stance:    [value]
  points_scale:    [value]
  sprint_auto_add: [value]
  branch_excludes: [comma-separated list]
  github_repo:     [value or (none)]

[1] Save  [2] Go back and edit
```
```

Replace:

```markdown
```
Field            Current/Default    Description
──────────────────────────────────────────────────────────────────────
jira_project     [value]            Jira project key (required)
agile_stance     pragmatic          Quality gate behavior
points_scale     tshirt             Story point scale
sprint_auto_add  false              Auto-add to sprint on jira-start
branch_excludes  main, master       Branches that skip all hooks
github_repo      (none)             GitHub repo URL for PR linking
```
```

with:

```markdown
```
Field            Current/Default    Description
──────────────────────────────────────────────────────────────────────
jira_projects    [value]            Jira project keys this repo tracks (required)
default_project  [value]            Default project when none is given (required)
agile_stance     pragmatic          Quality gate behavior
points_scale     tshirt             Story point scale
sprint_auto_add  false              Auto-add to sprint on jira-start
branch_excludes  main, master       Branches that skip all hooks
github_repo      (none)             GitHub repo URL for PR linking
```
```

- [ ] **Step 4: Re-key the transitions seed pass and story-points discovery per project (Step 5)**

Replace:

```markdown
### Seed transitions (best-effort)

This only seeds statuses that already have at least one existing issue. Anything else
fills in lazily later, the first time a skill hits a cache miss — that self-heal logic
lives in the other skills, not here.

1. Find the distinct issue types in `jira_project`: call
   `mcp__claude_ai_Atlassian__searchJiraIssuesUsingJql` with
   `project = {jira_project} ORDER BY issuetype` and read the `issuetype` field off the
   returned issues.
2. For each issue type, sample issues across distinct statuses: call
   `mcp__claude_ai_Atlassian__searchJiraIssuesUsingJql` with
   `project = {jira_project} AND issuetype = "{type}" ORDER BY status`. One issue per
   distinct status is enough — skip statuses you already have a sample for.
3. For each sampled issue, call `mcp__claude_ai_Atlassian__getTransitionsForJiraIssue`.
   Merge the result into `transitions.{issueType}.{fromStatus}`, mapping each returned
   transition's target status name to its transition ID.

### Discover the story-points field

For each issue type found above:

1. Call `mcp__claude_ai_Atlassian__getJiraIssueTypeMetaWithFields`.
2. Scan the field list for name matches (case-insensitive): "Story Points", "Story
   point estimate", "T-Shirt Size", "Size", "Estimate".
3. If exactly one field matches, cache it under `story_points_field.{issueType}`:
   - Numeric schema field → `{ "field_id": ..., "field_name": ..., "type": "number" }`.
   - Select-list schema field → `{ "field_id": ..., "field_name": ..., "type": "option",
     "values": [...] }`. Build `values` from the field's `allowedValues`, one entry per
     option: `{ "id": "<option id>", "value": "<option label>" }`. Cache the option IDs,
     not just the labels — writing the field later requires the ID.
4. If more than one field matches, or none do, do not guess. Show the candidates as a
   picker:

   ```
   Multiple possible story-points fields found for {issueType}:

   [1] Story Points (customfield_10016)
   [2] Story point estimate (customfield_10024)
   [3] Enter a field ID manually
   [4] Skip this issue type
   ```

   Cache whichever the user picks. If the user types a field ID manually, ask them
   whether it is numeric or a select list and cache it accordingly.
```

with:

```markdown
### Seed transitions and fields, per configured project (best-effort)

This only seeds statuses that already have at least one existing issue. Anything else
fills in lazily later, the first time a skill hits a cache miss — that self-heal logic
lives in the other skills, not here. Repeat this whole subsection for every project in
`jira_projects` (or the single implicit project if the config wasn't migrated).

For each `{project}` in `jira_projects`:

1. Find the distinct issue types in `{project}`: call
   `mcp__claude_ai_Atlassian__searchJiraIssuesUsingJql` with
   `project = {project} ORDER BY issuetype` and read the `issuetype` field off the
   returned issues.
2. For each issue type, sample issues across distinct statuses: call
   `mcp__claude_ai_Atlassian__searchJiraIssuesUsingJql` with
   `project = {project} AND issuetype = "{type}" ORDER BY status`. One issue per
   distinct status is enough — skip statuses you already have a sample for.
3. For each sampled issue, call `mcp__claude_ai_Atlassian__getTransitionsForJiraIssue`.
   Merge the result into `transitions.{project}.{issueType}.{fromStatus}`, mapping each
   returned transition's target status name to its transition ID.
4. For each issue type found in step 1, discover the story-points field:
   1. Call `mcp__claude_ai_Atlassian__getJiraIssueTypeMetaWithFields`.
   2. Scan the field list for name matches (case-insensitive): "Story Points", "Story
      point estimate", "T-Shirt Size", "Size", "Estimate".
   3. If exactly one field matches, cache it under
      `story_points_field.{project}.{issueType}`:
      - Numeric schema field → `{ "field_id": ..., "field_name": ..., "type": "number" }`.
      - Select-list schema field → `{ "field_id": ..., "field_name": ..., "type":
        "option", "values": [...] }`. Build `values` from the field's `allowedValues`,
        one entry per option: `{ "id": "<option id>", "value": "<option label>" }`.
        Cache the option IDs, not just the labels — writing the field later requires
        the ID.
   4. If more than one field matches, or none do, do not guess. Show the candidates as
      a picker:

      ```
      Multiple possible story-points fields found for {project}/{issueType}:

      [1] Story Points (customfield_10016)
      [2] Story point estimate (customfield_10024)
      [3] Enter a field ID manually
      [4] Skip this issue type
      ```

      Cache whichever the user picks. If the user types a field ID manually, ask them
      whether it is numeric or a select list and cache it accordingly.
```

- [ ] **Step 5: Add a one-time `cloud_id` discovery before the per-project seed pass**

In the same Step 5 section, replace:

```markdown
If [1]: skip the rest of this step. If [2]: overwrite with the `{}` scaffold, then
continue below.

### Seed transitions and fields, per configured project (best-effort)
```

with:

```markdown
If [1]: skip the rest of this step. If [2]: overwrite with the `{}` scaffold, then
continue below.

### Discover the Atlassian cloud ID (once)

If `cloud_id` isn't already cached, call
`mcp__claude_ai_Atlassian__getAccessibleAtlassianResources` and cache the returned site's
`id` as `cloud_id` at the top level of `.jira-workflow.cache.json`. If more than one site
is returned, ask the user which one this repo's Jira projects live on before caching —
this plugin assumes one Atlassian cloud instance per repo config.

### Seed transitions and fields, per configured project (best-effort)
```

- [ ] **Step 6: Update the write/report step**

Replace:

```markdown
### Write and report

Write the merged result to `.jira-workflow.cache.json` with `cached_at` set to the
current ISO timestamp. Report:

```
Seeded transitions for N status(es) across M issue type(s). Story-points field cached
for M issue type(s):
  {issueType}: {field_name} ({field_id})
```
```

with:

```markdown
### Write and report

Write the merged result to `.jira-workflow.cache.json` with `cached_at` set to the
current ISO timestamp. Report per project:

```
Cloud ID cached: {cloud_id}

WEB: seeded transitions for N status(es) across M issue type(s). Story-points field
  cached for M issue type(s):
    {issueType}: {field_name} ({field_id})
API: seeded transitions for N status(es) across M issue type(s). Story-points field
  cached for M issue type(s):
    {issueType}: {field_name} ({field_id})
```
```

- [ ] **Step 7: Bump the plugin version**

In `plugins/jira-workflow/.claude-plugin/plugin.json`, change `"version": "0.1.6"` to
`"version": "0.1.7"`.

In `.claude-plugin/marketplace.json`, find the `jira-workflow` entry's `version` field
and change it to match (`0.1.7`), per this repo's CLAUDE.md version-sync rule.

- [ ] **Step 8: Verify manually**

Read the full edited `plugins/jira-workflow/skills/jira-setup/SKILL.md` top to bottom.
Confirm: frontmatter untouched, Step numbering still sequential (Steps 1–7 unchanged
except the content edited above), no leftover reference to a bare `{jira_project}`
placeholder anywhere in the file (`grep -n 'jira_project' plugins/jira-workflow/skills/jira-setup/SKILL.md`
should return nothing — every remaining reference should be `jira_projects` or a
per-project `{project}` placeholder).

- [ ] **Step 9: Commit**

```bash
git add plugins/jira-workflow/skills/jira-setup/SKILL.md plugins/jira-workflow/.claude-plugin/plugin.json .claude-plugin/marketplace.json
git commit -m "feat(jira-workflow): jira-setup supports multiple projects, migrates legacy config, caches cloud_id"
```

---

### Task 4: Issue-key skills — project-scoped cache lookups

**Files:**
- Modify: `plugins/jira-workflow/skills/jira-transition/SKILL.md`
- Modify: `plugins/jira-workflow/skills/jira-done/SKILL.md`
- Modify: `plugins/jira-workflow/skills/jira-pr/SKILL.md`
- Modify: `plugins/jira-workflow/skills/jira-quality/SKILL.md`

**Interfaces:**
- Consumes: the re-keyed cache shape from Task 3 (`transitions.{project}.{issueType}...`, `story_points_field.{project}.{issueType}`).
- Produces: nothing new — these skills already take an issue key; this task only changes which cache path they read/write.

These skills already infer the project from the issue key's prefix implicitly (the key
IS the project, e.g. `API-42` → project `API`) — no new argument needed. The only change
is prefixing every cache lookup/write path with that project.

- [ ] **Step 1: `jira-transition` — replace the cache lookup**

In `plugins/jira-workflow/skills/jira-transition/SKILL.md`, replace:

```markdown
If a target state was given, look up the transition ID first in
`.jira-workflow.cache.json`:
`transitions[<issue type>][<current status>][<target status>]`.

- **Cache hit:** use the cached transition ID. Skip
  `mcp__claude_ai_Atlassian__getTransitionsForJiraIssue` entirely.
- **Cache miss** (file missing, or the issue type, status, or target isn't
  cached): call `mcp__claude_ai_Atlassian__getTransitionsForJiraIssue`.
  Find the matching transition (case-insensitive). If there is no match,
  show the picker. Write the newly-discovered issueType/fromStatus →
  toStatus:id mapping into `.jira-workflow.cache.json` (merge into
  existing content, don't clobber other cached entries; create the file
  if it doesn't exist) and update `cached_at`.

If no target state was given, call
`mcp__claude_ai_Atlassian__getTransitionsForJiraIssue` directly — a cache
lookup can't help when the target is unknown. Show the current status and
available next states as the picker. Write every transition learned
(the full issueType/fromStatus → toStatus:id set) into
`.jira-workflow.cache.json` the same way, so a later targeted call for
this combo hits the cache.
```

with:

```markdown
The issue key's prefix is its project (e.g. `API-42` → project `API`). If a target
state was given, look up the transition ID first in `.jira-workflow.cache.json`:
`transitions[<project>][<issue type>][<current status>][<target status>]`.

- **Cache hit:** use the cached transition ID. Skip
  `mcp__claude_ai_Atlassian__getTransitionsForJiraIssue` entirely.
- **Cache miss** (file missing, or the project, issue type, status, or target isn't
  cached): call `mcp__claude_ai_Atlassian__getTransitionsForJiraIssue`.
  Find the matching transition (case-insensitive). If there is no match,
  show the picker. Write the newly-discovered project/issueType/fromStatus →
  toStatus:id mapping into `.jira-workflow.cache.json` (merge into
  existing content, don't clobber other cached entries; create the file
  if it doesn't exist) and update `cached_at`.

If no target state was given, call
`mcp__claude_ai_Atlassian__getTransitionsForJiraIssue` directly — a cache
lookup can't help when the target is unknown. Show the current status and
available next states as the picker. Write every transition learned
(the full project/issueType/fromStatus → toStatus:id set) into
`.jira-workflow.cache.json` the same way, so a later targeted call for
this combo hits the cache.
```

- [ ] **Step 2: `jira-done` — replace the cache lookup**

In `plugins/jira-workflow/skills/jira-done/SKILL.md`, replace:

```markdown
Look up the transition ID first in `.jira-workflow.cache.json`:
`transitions[<issue type>][<current status>]["Done"]`.

- **Cache hit:** use the cached transition ID. Skip
  `mcp__claude_ai_Atlassian__getTransitionsForJiraIssue` entirely.
- **Cache miss** (file missing, or the issue type, status, or target isn't
  cached): call `mcp__claude_ai_Atlassian__getTransitionsForJiraIssue` and
  select "Done". Write the newly-discovered issueType/fromStatus/toStatus →
  transition ID mapping into `.jira-workflow.cache.json` (merge into
  existing content, don't clobber other cached entries; create the file
  if it doesn't exist) and update `cached_at`.
```

with:

```markdown
The issue key's prefix is its project (e.g. `API-42` → project `API`). Look up the
transition ID first in `.jira-workflow.cache.json`:
`transitions[<project>][<issue type>][<current status>]["Done"]`.

- **Cache hit:** use the cached transition ID. Skip
  `mcp__claude_ai_Atlassian__getTransitionsForJiraIssue` entirely.
- **Cache miss** (file missing, or the project, issue type, status, or target isn't
  cached): call `mcp__claude_ai_Atlassian__getTransitionsForJiraIssue` and
  select "Done". Write the newly-discovered project/issueType/fromStatus/toStatus →
  transition ID mapping into `.jira-workflow.cache.json` (merge into
  existing content, don't clobber other cached entries; create the file
  if it doesn't exist) and update `cached_at`.
```

- [ ] **Step 3: `jira-pr` — replace the cache lookup**

In `plugins/jira-workflow/skills/jira-pr/SKILL.md`, replace:

```markdown
Look up the transition ID first in `.jira-workflow.cache.json`:
`transitions[<issue type>][<current status>]["In Review"]`.

- **Cache hit:** use the cached transition ID. Skip
  `mcp__claude_ai_Atlassian__getTransitionsForJiraIssue` entirely.
- **Cache miss** (file missing, or the issue type, status, or target isn't
  cached): call `mcp__claude_ai_Atlassian__getTransitionsForJiraIssue` to
  list valid transitions. Select the transition matching "In Review".
  Write the newly-discovered issueType/fromStatus/toStatus → transition ID
  mapping into `.jira-workflow.cache.json` (merge into existing content,
  don't clobber other cached entries; create the file if it doesn't exist)
  and update `cached_at`.
```

with:

```markdown
The issue key's prefix is its project (e.g. `API-42` → project `API`). Look up the
transition ID first in `.jira-workflow.cache.json`:
`transitions[<project>][<issue type>][<current status>]["In Review"]`.

- **Cache hit:** use the cached transition ID. Skip
  `mcp__claude_ai_Atlassian__getTransitionsForJiraIssue` entirely.
- **Cache miss** (file missing, or the project, issue type, status, or target isn't
  cached): call `mcp__claude_ai_Atlassian__getTransitionsForJiraIssue` to
  list valid transitions. Select the transition matching "In Review".
  Write the newly-discovered project/issueType/fromStatus/toStatus → transition ID
  mapping into `.jira-workflow.cache.json` (merge into existing content,
  don't clobber other cached entries; create the file if it doesn't exist)
  and update `cached_at`.
```

- [ ] **Step 4: `jira-quality` — replace the story-points cache lookup**

In `plugins/jira-workflow/skills/jira-quality/SKILL.md`, replace:

```markdown
- Story points: resolve the field via `.jira-workflow.cache.json` (project
  root). Look up `story_points_field[<issue type>]`.
  - **Cache hit:** read the value at `field_id` directly. If
    `type: "option"`, match the returned id/value against `values` to get
    the T-shirt label.
  - **Cache miss:** fall back to checking `customfield_10016`,
    `customfield_10028`, and `story_points` (field name varies by Jira
    setup — check all three). Once one succeeds, write
    `{field_id, field_name, type, values}` into
    `.jira-workflow.cache.json` under `story_points_field[<issue type>]`
    (read-modify-write merge, update `cached_at`) so future checks skip
    the guess.
```

with:

```markdown
- Story points: the issue key's prefix is its project (e.g. `API-42` → project
  `API`). Resolve the field via `.jira-workflow.cache.json` (project root). Look up
  `story_points_field[<project>][<issue type>]`.
  - **Cache hit:** read the value at `field_id` directly. If
    `type: "option"`, match the returned id/value against `values` to get
    the T-shirt label.
  - **Cache miss:** fall back to checking `customfield_10016`,
    `customfield_10028`, and `story_points` (field name varies by Jira
    setup — check all three). Once one succeeds, write
    `{field_id, field_name, type, values}` into
    `.jira-workflow.cache.json` under `story_points_field[<project>][<issue type>]`
    (read-modify-write merge, update `cached_at`) so future checks skip
    the guess.
```

- [ ] **Step 5: Verify manually**

For each of the 4 files, `grep -n 'story_points_field\[<issue type>\]\|transitions\[<issue type>\]'`
should return nothing — every remaining bracketed cache path should include a
`[<project>]` segment.

- [ ] **Step 6: Commit**

```bash
git add plugins/jira-workflow/skills/jira-transition/SKILL.md plugins/jira-workflow/skills/jira-done/SKILL.md plugins/jira-workflow/skills/jira-pr/SKILL.md plugins/jira-workflow/skills/jira-quality/SKILL.md
git commit -m "feat(jira-workflow): resolve project from issue key for cache lookups"
```

---

### Task 5: `jira-quality-checker` agent — project-scoped, read-only cache lookup

**Files:**
- Modify: `plugins/jira-workflow/agents/jira-quality-checker.md`

**Interfaces:**
- Consumes: the re-keyed cache shape from Task 3. Read-only — never writes (its `tools:` frontmatter only lists `Read`).

- [ ] **Step 1: Replace the cache lookup in the "Story Points" criterion**

In `plugins/jira-workflow/agents/jira-quality-checker.md`, replace:

```markdown
3. **Story Points**
   - Read `.jira-workflow.cache.json` at the project root, if it exists,
     and look up `story_points_field[<issue type>]`.
   - **Cache hit:** check only the cached `field_id` for a non-null value
     (non-zero if `type: "number"`; any matched entry in `values` if
     `type: "option"`).
   - **Cache miss** (or no cache file — you have Read-only tools, so you
     never write it): fall back to checking `customfield_10016`,
     `customfield_10028`, `story_points`, and `points` fields for a
     non-null, non-zero value.
```

with:

```markdown
3. **Story Points**
   - The issue key's prefix is its project (e.g. `API-42` → project `API`). Read
     `.jira-workflow.cache.json` at the project root, if it exists, and look up
     `story_points_field[<project>][<issue type>]`.
   - **Cache hit:** check only the cached `field_id` for a non-null value
     (non-zero if `type: "number"`; any matched entry in `values` if
     `type: "option"`).
   - **Cache miss** (or no cache file — you have Read-only tools, so you
     never write it): fall back to checking `customfield_10016`,
     `customfield_10028`, `story_points`, and `points` fields for a
     non-null, non-zero value.
```

- [ ] **Step 2: Replace the cache reference in "Edge Cases"**

In the same file, replace:

```markdown
- If `.jira-workflow.cache.json` has no entry for the issue's type, or
  doesn't exist, check all four known fallback field names and report
  which one was found (or that none were found). This agent is read-only
  and never writes the cache — the calling skill (e.g. jira-quality,
  jira-create) self-heals it on a cache miss.
```

with:

```markdown
- If `.jira-workflow.cache.json` has no entry for the issue's project and type, or
  doesn't exist, check all four known fallback field names and report
  which one was found (or that none were found). This agent is read-only
  and never writes the cache — the calling skill (e.g. jira-quality,
  jira-create) self-heals it on a cache miss.
```

- [ ] **Step 3: Verify manually**

`grep -n 'story_points_field\[<issue type>\]' plugins/jira-workflow/agents/jira-quality-checker.md`
should return nothing.

- [ ] **Step 4: Commit**

```bash
git add plugins/jira-workflow/agents/jira-quality-checker.md
git commit -m "feat(jira-workflow): jira-quality-checker resolves project for cache lookups"
```

---

### Task 6: No-key skills — optional project argument + default_project

**Files:**
- Modify: `plugins/jira-workflow/skills/jira-create/SKILL.md`
- Modify: `plugins/jira-workflow/skills/jira-find/SKILL.md`
- Modify: `plugins/jira-workflow/skills/jira-groom/SKILL.md`

**Interfaces:**
- Consumes: `jira_projects`/`default_project` from Task 3's config schema; re-keyed cache from Task 3.
- Produces: an `argument-hint` convention (`[project-key] ...`) other tasks don't depend on, but keep consistent with Task 7's sprint skills.

- [ ] **Step 1: `jira-create` — accept an optional project argument**

In `plugins/jira-workflow/skills/jira-create/SKILL.md`, replace:

```markdown
### Step 6 — Write to Jira

Read `jira_project` from `.jira-workflow.json` (merged with
`.jira-workflow.local.json` if present). Call
`mcp__claude_ai_Atlassian__createJiraIssue` with:
- `project.key`: `jira_project` from config
```

with:

```markdown
### Step 6 — Write to Jira

Resolve the target project: if a project key was given as an argument, use it —
reject with an error if it isn't in `jira_projects`. Otherwise use `default_project`
from `.jira-workflow.json` (merged with `.jira-workflow.local.json` if present). Call
`mcp__claude_ai_Atlassian__createJiraIssue` with:
- `project.key`: the resolved project
```

Also replace the story-points cache lookup added earlier in Step 5:

```markdown
Read `.jira-workflow.cache.json` at the project root, if it exists. Look up
`story_points_field[<issue type>]` for the issue type chosen in Step 1.
```

with:

```markdown
Read `.jira-workflow.cache.json` at the project root, if it exists. Look up
`story_points_field[<project>][<issue type>]` for the project resolved in Step 6 and
the issue type chosen in Step 1.
```

and:

```markdown
that succeeds, write `{field_id, field_name, type, values}` (omit `values`
for a `number` field) into `.jira-workflow.cache.json` under
`story_points_field[<issue type>]`. Read-modify-write: merge with any
```

with:

```markdown
that succeeds, write `{field_id, field_name, type, values}` (omit `values`
for a `number` field) into `.jira-workflow.cache.json` under
`story_points_field[<project>][<issue type>]`. Read-modify-write: merge with any
```

Update the frontmatter `argument-hint` to include the optional project key (check its
current value with `grep -n 'argument-hint' plugins/jira-workflow/skills/jira-create/SKILL.md`
and prepend `[project-key]` to it, e.g. `"[project-key] <summary>"` — keep whatever
existing hint text follows).

- [ ] **Step 2: `jira-find` — accept an optional project argument**

In `plugins/jira-workflow/skills/jira-find/SKILL.md`, replace:

```markdown
Read `jira_project` from `.jira-workflow.json` at the project root, merged
with `.jira-workflow.local.json` if present. Use it to build the key
pattern (e.g. `MYPROJ-[0-9]+`) and extract a project key. If found, fetch
the issue directly and skip the JQL search — the branch name is authoritative.
```

with:

```markdown
Read `jira_projects` from `.jira-workflow.json` at the project root, merged
with `.jira-workflow.local.json` if present. Build a key pattern matching any
configured project (e.g. `(WEB|API)-[0-9]+`) and extract a project key. If found,
fetch the issue directly and skip the JQL search — the branch name is authoritative.
```

Replace:

```markdown
Grep for `Jira-Issue: {jira_project}-[0-9]+` in full commit bodies. Do not
use `--oneline` — the trailer lives in the body. Collect all unique keys found.
```

with:

```markdown
Grep for a `Jira-Issue:` trailer matching any configured project's key pattern in full
commit bodies. Do not use `--oneline` — the trailer lives in the body. Collect all
unique keys found.
```

Replace:

```markdown
Build a JQL query combining the signals. Read `jira_project` from
`.jira-workflow.json` and substitute below:

```
project = {jira_project}
AND status != Done
```
```

with:

```markdown
Build a JQL query combining the signals. Resolve the target project: use a project key
argument if one was given (reject if it isn't in `jira_projects`), otherwise use
`default_project` from `.jira-workflow.json`. Substitute below:

```
project = {project}
AND status != Done
```
```

Update the frontmatter `argument-hint` the same way as Task 6 Step 1 (prepend
`[project-key]`).

- [ ] **Step 3: `jira-groom` — accept an optional project argument**

In `plugins/jira-workflow/skills/jira-groom/SKILL.md`, replace:

```markdown
Read `jira_project` from `.jira-workflow.json` (merged with
`.jira-workflow.local.json` if present). Default query:
```jql
project = {jira_project}
AND status in (Backlog, "In Progress")
```
```

with:

```markdown
Resolve the target project: use a project key argument if one was given (reject if it
isn't in `jira_projects`), otherwise use `default_project` from `.jira-workflow.json`
(merged with `.jira-workflow.local.json` if present). Default query:
```jql
project = {project}
AND status in (Backlog, "In Progress")
```
```

Also replace the story-points cache reference in the DoR checklist:

```markdown
- Story points set — resolve the field via `.jira-workflow.cache.json`
  (project root): look up `story_points_field[<issue type>]`. On a cache
  hit, check `field_id` directly. On a cache miss, fall back to
  `customfield_10016`, `customfield_10028`, or `story_points`, and once
  one succeeds, write `{field_id, field_name, type, values}` into
  `.jira-workflow.cache.json` under `story_points_field[<issue type>]`
  (read-modify-write merge, update `cached_at`).
```

with:

```markdown
- Story points set — resolve the field via `.jira-workflow.cache.json`
  (project root): look up `story_points_field[<project>][<issue type>]` for the
  project resolved above. On a cache hit, check `field_id` directly. On a cache
  miss, fall back to `customfield_10016`, `customfield_10028`, or `story_points`,
  and once one succeeds, write `{field_id, field_name, type, values}` into
  `.jira-workflow.cache.json` under `story_points_field[<project>][<issue type>]`
  (read-modify-write merge, update `cached_at`).
```

Update the frontmatter `argument-hint` the same way (prepend `[project-key]`).

- [ ] **Step 4: Verify manually**

```bash
grep -n 'jira_project\b' plugins/jira-workflow/skills/jira-create/SKILL.md plugins/jira-workflow/skills/jira-find/SKILL.md plugins/jira-workflow/skills/jira-groom/SKILL.md
```

Expected: no output (every reference should now say `jira_projects`, `default_project`,
or a resolved `{project}` placeholder — not the old singular `jira_project`).

- [ ] **Step 5: Commit**

```bash
git add plugins/jira-workflow/skills/jira-create/SKILL.md plugins/jira-workflow/skills/jira-find/SKILL.md plugins/jira-workflow/skills/jira-groom/SKILL.md
git commit -m "feat(jira-workflow): jira-create/find/groom accept an optional project argument"
```

---

### Task 7: Sprint skills — optional project argument + default_project

**Files:**
- Modify: `plugins/jira-workflow/skills/jira-sprint/SKILL.md`
- Modify: `plugins/jira-workflow/skills/jira-sprint-plan/SKILL.md`
- Modify: `plugins/jira-workflow/skills/jira-sprint-review/SKILL.md`

**Interfaces:**
- Consumes: same as Task 6.
- Produces: nothing new.

Same pattern as Task 6, applied to the three sprint skills. Each scans exactly one
project per invocation — never all configured projects at once (per the design's
explicit non-goal).

- [ ] **Step 1: `jira-sprint` — resolve project**

In `plugins/jira-workflow/skills/jira-sprint/SKILL.md`, replace:

```markdown
Read `jira_project` from `.jira-workflow.json` (merged with
`.jira-workflow.local.json` if present). Fetch the board:
```
GET /rest/agile/1.0/board?projectKeyOrId={jira_project}
```
```

with:

```markdown
Resolve the target project: use a project key argument if one was given (reject if it
isn't in `jira_projects`), otherwise use `default_project` from `.jira-workflow.json`
(merged with `.jira-workflow.local.json` if present). Fetch the board:
```
GET /rest/agile/1.0/board?projectKeyOrId={project}
```
```

Replace:

```markdown
**Resolving story points:** read `.jira-workflow.cache.json` (project
root), if it exists, and look up `story_points_field[<issue type>]` per
issue's type — a sprint can mix issue types with different fields. On a
cache hit, read `field_id` directly (map the id/value in `values` back to
the T-shirt label if `type: "option"`). On a cache miss, fall back to
checking `customfield_10016`, `customfield_10028`, or `story_points`.
This skill is read-only — it does not write newly-discovered fields back
to the cache; that self-heal happens in jira-quality or jira-create.
```

with:

```markdown
**Resolving story points:** read `.jira-workflow.cache.json` (project
root), if it exists, and look up `story_points_field[<project>][<issue type>]` per
issue's type — a sprint can mix issue types with different fields. On a
cache hit, read `field_id` directly (map the id/value in `values` back to
the T-shirt label if `type: "option"`). On a cache miss, fall back to
checking `customfield_10016`, `customfield_10028`, or `story_points`.
This skill is read-only — it does not write newly-discovered fields back
to the cache; that self-heal happens in jira-quality or jira-create.
```

- [ ] **Step 2: `jira-sprint-plan` — resolve project**

In `plugins/jira-workflow/skills/jira-sprint-plan/SKILL.md`, replace:

```markdown
Read `jira_project` from `.jira-workflow.json` (merged with
`.jira-workflow.local.json` if present):
```jql
project = {jira_project}
AND status = Backlog
AND sprint is EMPTY
ORDER BY priority DESC, updated DESC
```
```

with:

```markdown
Resolve the target project: use a project key argument if one was given (reject if it
isn't in `jira_projects`), otherwise use `default_project` from `.jira-workflow.json`
(merged with `.jira-workflow.local.json` if present):
```jql
project = {project}
AND status = Backlog
AND sprint is EMPTY
ORDER BY priority DESC, updated DESC
```
```

Replace the same "Resolving story points" paragraph as Step 1 (identical text in this
file) the same way — add `[<project>]` to both `story_points_field[...]` occurrences.

Replace:

```markdown
If `--capacity` is not provided, use the 3-sprint rolling velocity:
```jql
project = {jira_project} AND sprint in closedSprints() ORDER BY sprint DESC
```
```

with:

```markdown
If `--capacity` is not provided, use the 3-sprint rolling velocity:
```jql
project = {project} AND sprint in closedSprints() ORDER BY sprint DESC
```
```

- [ ] **Step 3: `jira-sprint-review` — resolve project**

In `plugins/jira-workflow/skills/jira-sprint-review/SKILL.md`, replace:

```markdown
Identify the target sprint. Read `jira_project` from `.jira-workflow.json`
(merged with `.jira-workflow.local.json` if present). Fetch all issues:
```jql
project = {jira_project} AND sprint = "Sprint 12"
ORDER BY status, priority
```
```

with:

```markdown
Identify the target sprint. Resolve the target project: use a project key argument if
one was given (reject if it isn't in `jira_projects`), otherwise use `default_project`
from `.jira-workflow.json` (merged with `.jira-workflow.local.json` if present). Fetch
all issues:
```jql
project = {project} AND sprint = "Sprint 12"
ORDER BY status, priority
```
```

Replace the same "Resolving story points" paragraph as Step 1 (identical text in this
file) the same way — add `[<project>]` to both `story_points_field[...]` occurrences.

Update the frontmatter `argument-hint` in all three files the same way as Task 6
(prepend `[project-key]`, keeping existing hint content after it).

- [ ] **Step 4: Verify manually**

```bash
grep -n 'jira_project\b\|story_points_field\[<issue type>\]' plugins/jira-workflow/skills/jira-sprint/SKILL.md plugins/jira-workflow/skills/jira-sprint-plan/SKILL.md plugins/jira-workflow/skills/jira-sprint-review/SKILL.md
```

Expected: no output.

- [ ] **Step 5: Commit**

```bash
git add plugins/jira-workflow/skills/jira-sprint/SKILL.md plugins/jira-workflow/skills/jira-sprint-plan/SKILL.md plugins/jira-workflow/skills/jira-sprint-review/SKILL.md
git commit -m "feat(jira-workflow): sprint skills accept an optional project argument"
```

---

### Task 8: `jira-context-analyzer` agent — multi-project key detection

**Files:**
- Modify: `plugins/jira-workflow/agents/jira-context-analyzer.md`

**Interfaces:**
- Consumes: `jira_projects` from config (this agent reads config directly via `jq`, not through `load-config.sh`, since it runs as a standalone agent, not a hook).

- [ ] **Step 1: Read the project list instead of a single value**

In `plugins/jira-workflow/agents/jira-context-analyzer.md`, replace:

```bash
project_root=$(git rev-parse --show-toplevel 2>/dev/null || echo "$PWD")
jira_project=$(jq -rs '.[0] * .[1] | .jira_project // ""' \
  "$project_root/.jira-workflow.json" \
  "${project_root}/.jira-workflow.local.json" 2>/dev/null || echo "")
```

with:

```bash
project_root=$(git rev-parse --show-toplevel 2>/dev/null || echo "$PWD")
jira_projects=$(jq -rs '
  .[0] * .[1] |
  if (.jira_projects // empty) != empty then .jira_projects | join("|")
  elif (.jira_project // empty) != empty then .jira_project
  else "" end
' "$project_root/.jira-workflow.json" "${project_root}/.jira-workflow.local.json" 2>/dev/null || echo "")
```

- [ ] **Step 2: Update the key-pattern construction and extraction instructions**

Replace:

```markdown
Use `$jira_project` from the config read above to build key patterns
(e.g. if `jira_project=MYPROJ`, the pattern is `MYPROJ-[0-9]+`).

1. **Branch name** — grep `{jira_project}-[0-9]+` from the branch name. If
   found, this is authoritative. Set `confidence: high` and `primary_key`
   to the extracted key.

2. **Commit trailers** — grep `Jira-Issue:\s*({jira_project}-[0-9]+)` from
```

with:

```markdown
Use `$jira_projects` from the config read above to build the key pattern — an
alternation of every configured project (e.g. if `jira_projects=WEB|API`, the pattern
is `(WEB|API)-[0-9]+`).

1. **Branch name** — grep `({jira_projects})-[0-9]+` from the branch name. If
   found, this is authoritative. Set `confidence: high` and `primary_key`
   to the extracted key.

2. **Commit trailers** — grep `Jira-Issue:\s*(({jira_projects})-[0-9]+)` from
```

- [ ] **Step 3: Update the JQL construction fallback**

Replace:

```markdown
When no direct key is found, build a JQL query from the keyword set using
`$jira_project` from config:

```jql
project = {jira_project}
AND status != Done
```
```

with:

```markdown
When no direct key is found, build a JQL query from the keyword set. If exactly one
project is configured, use it. If multiple are configured, search across all of them:

```jql
project in ({jira_projects_comma_separated})
AND status != Done
```
```

- [ ] **Step 4: Verify manually**

`grep -n 'jira_project\b' plugins/jira-workflow/agents/jira-context-analyzer.md` should
return nothing.

- [ ] **Step 5: Commit**

```bash
git add plugins/jira-workflow/agents/jira-context-analyzer.md
git commit -m "feat(jira-workflow): jira-context-analyzer detects keys from any configured project"
```

---

### Task 9: Docs, final structural verification, and format pass

**Files:**
- Modify: `plugins/jira-workflow/settings.example.md`
- Modify: `plugins/jira-workflow/references/conventions.md`

**Interfaces:**
- Consumes: nothing — pure documentation of the schema landed in Tasks 1–8.

- [ ] **Step 1: Update `settings.example.md`'s Quick Start and Shared Config sections**

Replace:

```markdown
1. Copy `jira-workflow.example.json` to your project root as `.jira-workflow.json`.
2. Set `jira_project` to your Jira project key (e.g. `"MYPROJ"`).
3. Optionally copy `jira-workflow.local.example.json` as
   `.jira-workflow.local.json` and set your `user_prefix`.
```

with:

```markdown
1. Copy `jira-workflow.example.json` to your project root as `.jira-workflow.json`.
2. Set `jira_projects` to your Jira project key(s) (e.g. `["MYPROJ"]`) and
   `default_project` to which one to use when a skill needs a project and none is
   given (e.g. `"MYPROJ"`).
3. Optionally copy `jira-workflow.local.example.json` as
   `.jira-workflow.local.json` and set your `user_prefix`.
```

Replace:

```json
{
  "jira_project": "MYPROJ",
  "agile_stance": "pragmatic",
```

with:

```json
{
  "jira_projects": ["MYPROJ"],
  "default_project": "MYPROJ",
  "agile_stance": "pragmatic",
```

Replace:

```markdown
| Key               | Required | Default             | Description                                                          |
| ----------------- | -------- | ------------------- | -------------------------------------------------------------------- |
| `jira_project`    | Yes      | —                   | Jira project key (e.g. `MYPROJ`, `ACME`)                             |
| `agile_stance`    | No       | `pragmatic`         | Quality gate behavior (see below)                                    |
```

with:

```markdown
| Key               | Required | Default             | Description                                                          |
| ----------------- | -------- | ------------------- | -------------------------------------------------------------------- |
| `jira_projects`   | Yes      | —                   | Jira project key(s) this repo tracks (e.g. `["MYPROJ"]`, `["WEB","API"]`) |
| `default_project` | Yes      | —                   | Which configured project to use when a skill needs one and none is given |
| `agile_stance`    | No       | `pragmatic`         | Quality gate behavior (see below)                                    |
```

Add a short migration note right after the `Shared Config` heading's intro paragraph
(before the JSON example), noting: "Existing single-project configs (`jira_project`
instead of `jira_projects`/`default_project`) keep working unmigrated — every skill and
hook falls back to treating `jira_project` as a single-entry project list. Run
`/jira-workflow:jira-setup` to migrate to the new fields when ready."

- [ ] **Step 2: Update the Cache File section's example JSON**

Replace:

```json
{
  "transitions": {
    "Story": { "In Progress": { "Done": "31" } }
  },
  "story_points_field": {
    "Story": { "field_id": "customfield_10016", "field_name": "Story Points", "type": "number" }
  },
  "cached_at": "2026-08-17T00:00:00Z"
}
```

with:

```json
{
  "cloud_id": "abc123-...",
  "transitions": {
    "MYPROJ": {
      "Story": { "In Progress": { "Done": "31" } }
    }
  },
  "story_points_field": {
    "MYPROJ": {
      "Story": { "field_id": "customfield_10016", "field_name": "Story Points", "type": "number" }
    }
  },
  "cached_at": "2026-08-17T00:00:00Z"
}
```

Replace:

```markdown
- `transitions` — issue type → current status → target status → transition ID.
- `story_points_field` — issue type → the custom field used for story points, plus its
  type (`number` or `option`) and, for `option` fields, the Jira option IDs.
```

with:

```markdown
- `cloud_id` — the Atlassian site ID, discovered once via
  `getAccessibleAtlassianResources`. Every MCP Atlassian call needs it.
- `transitions` — project → issue type → current status → target status → transition
  ID. Re-keyed by project because Jira scopes workflows per project, not just per
  issue type.
- `story_points_field` — project → issue type → the custom field used for story
  points, plus its type (`number` or `option`) and, for `option` fields, the Jira
  option IDs. Also project-scoped for the same reason.
```

- [ ] **Step 3: Update `references/conventions.md`**

Replace:

```markdown
All project-specific values (project key, branch prefix, etc.) come from
`.jira-workflow.json` at the repo root. `.jira-workflow.local.json` can
override them. Substitute `{jira_project}` and `{user_prefix}` below from
those config files.
```

with:

```markdown
All project-specific values (project keys, branch prefix, etc.) come from
`.jira-workflow.json` at the repo root. `.jira-workflow.local.json` can
override them. Substitute `{jira_project}` and `{user_prefix}` below with one of the
configured `jira_projects` (or `default_project` when a skill doesn't take one
explicitly) and your `user_prefix`.
```

(Every other `{jira_project}` placeholder further down in this file — in the commit
trailer example, branch naming examples, and PR title example — stays as a
single-instance placeholder; it's illustrating one issue's key, not the whole config.
No further changes needed there.)

- [ ] **Step 4: Run the full repo verification pass**

```bash
cd /Users/dev/Source-Personal/claude-plugins
bash ci/validate-plugins.sh
bash ci/test/lint-skills-test.sh
bash ci/test/validate-test.sh
bash plugins/jira-workflow/hooks/scripts/tests/load-config-test.sh
bash plugins/jira-workflow/hooks/scripts/tests/key-pattern-test.sh
python3 ~/.claude/skills/lib/format-md-tables.py \
  plugins/jira-workflow/README.md \
  plugins/jira-workflow/settings.example.md \
  plugins/jira-workflow/references/conventions.md \
  plugins/jira-workflow/skills/jira-setup/SKILL.md \
  plugins/jira-workflow/skills/jira-create/SKILL.md \
  plugins/jira-workflow/skills/jira-find/SKILL.md \
  plugins/jira-workflow/skills/jira-groom/SKILL.md \
  plugins/jira-workflow/skills/jira-transition/SKILL.md \
  plugins/jira-workflow/skills/jira-done/SKILL.md \
  plugins/jira-workflow/skills/jira-pr/SKILL.md \
  plugins/jira-workflow/skills/jira-quality/SKILL.md \
  plugins/jira-workflow/skills/jira-sprint/SKILL.md \
  plugins/jira-workflow/skills/jira-sprint-plan/SKILL.md \
  plugins/jira-workflow/skills/jira-sprint-review/SKILL.md \
  plugins/jira-workflow/agents/jira-context-analyzer.md \
  plugins/jira-workflow/agents/jira-quality-checker.md
for f in $(find plugins/jira-workflow -name "SKILL.md" -o -name "*.md" -path "*/agents/*"); do
  head -1 "$f" | grep -q '^---$' || echo "BAD frontmatter start: $f"
done
```

Expected: all `bash` invocations exit 0 / all tests report 0 failures; the frontmatter
loop prints nothing; `format-md-tables.py` reports each file `formatted` (or is a no-op
if already aligned).

- [ ] **Step 5: Commit**

```bash
git add plugins/jira-workflow/settings.example.md plugins/jira-workflow/references/conventions.md
git commit -m "docs(jira-workflow): document multi-project config, cache re-keying, and migration"
```
