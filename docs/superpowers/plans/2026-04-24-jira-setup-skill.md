# jira-setup Skill Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers-extended-cc:subagent-driven-development (recommended) or superpowers-extended-cc:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a `jira-setup` skill to the jira-workflow plugin that guides users through creating or updating `.jira-workflow.json` and `.jira-workflow.local.json`, and ensures the local file is gitignored.

**Architecture:** A single `SKILL.md` file at `plugins/jira-workflow/skills/jira-setup/SKILL.md`. Skills are auto-discovered — no registration needed. The skill detects existing config files, offers interactive or table mode, walks through shared then local config, and ends with a gitignore check.

**Tech Stack:** Markdown skill (YAML frontmatter + procedural instructions). No code, no build step.

---

### Task 8: Write the complete jira-setup SKILL.md

**Goal:** Create `plugins/jira-workflow/skills/jira-setup/SKILL.md` with all six sections per the approved spec.

**Files:**
- Create: `plugins/jira-workflow/skills/jira-setup/SKILL.md`

**Acceptance Criteria:**
- [ ] YAML frontmatter is valid with correct name, description, version, allowed-tools
- [ ] Step 1 detects project root and both config files, reports findings
- [ ] Step 2 presents a numbered picker for mode (interactive vs table)
- [ ] Step 3 covers all shared config fields with explanations before each interactive picker; table mode shows all fields with descriptions
- [ ] Step 4 handles local config — skips "do you want to configure?" if file missing, asks if file exists; same mode as Step 2
- [ ] Step 5 covers all three gitignore cases with numbered pickers
- [ ] Step 6 prints a final summary of all changes
- [ ] No open-ended questions (except free-text fields: `jira_project`, `user_prefix`, `github_repo`, `branch_excludes` manual edit)
- [ ] Interactive mode always explains each option before the picker line

**Verify:** Read the file and manually check each section exists and matches the spec. Then invoke `/jira-workflow:jira-setup` in a test project with no existing config and walk through interactive mode.

**Steps:**

- [ ] **Step 1: Create the skill file**

Create `plugins/jira-workflow/skills/jira-setup/SKILL.md` with this exact content:

````markdown
---
name: jira-setup
description: >
  Use when the user wants to set up or update jira-workflow configuration for the current
  project. Triggers on: "set up jira-workflow", "configure jira plugin", "create jira config",
  "update jira settings", "init jira-workflow", or "make sure local config is gitignored".
  Handles first-time setup and updates to existing .jira-workflow.json and
  .jira-workflow.local.json. Also ensures .jira-workflow.local.json is gitignored.
version: 0.1.0
argument-hint: ""
allowed-tools: ["Bash", "Read", "Write", "Edit"]
---

# Jira Setup

Configure the jira-workflow plugin for the current project. Creates or updates
`.jira-workflow.json` (shared, committed) and `.jira-workflow.local.json` (personal,
gitignored). Run anytime — handles both first-time setup and updates to existing config.

## Step 1 — Detect Project Root and Existing Config

Run:

```bash
root="${CLAUDE_PROJECT_DIR:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
echo "root:$root"
[ -f "$root/.jira-workflow.json" ]       && echo "shared:exists"  || echo "shared:missing"
[ -f "$root/.jira-workflow.local.json" ] && echo "local:exists"   || echo "local:missing"
```

Report findings to the user:
- "Found existing `.jira-workflow.json`. No `.jira-workflow.local.json`."
- "No config files found — starting fresh."
- "Found both config files."

If a file exists, read its current values using the Read tool. Use those values as
pre-selected defaults throughout all pickers.

## Step 2 — Choose Configuration Mode

Present this picker:

```
How would you like to configure your jira-workflow settings?

[1] Interactive — I'll walk through each setting one at a time with explanations
[2] Table — I'll show all current/default values at once; you tell me what to change
```

Remember the chosen mode. Apply it to both shared and local config. Do not ask again.

## Step 3 — Configure Shared Config (`.jira-workflow.json`)

### Interactive Mode

Walk through each field in order. Always show the explanation paragraph before the
picker line. Show the current value (from the file if it exists) or the default.

---

**`jira_project`** (required)

> What is your Jira project key? This is the uppercase prefix that appears on all your
> issues (e.g. `MYPROJ`, `ACME`, `PLAT`).
>
> Current value: `[value, or none if new]`

Accept free-text input. Re-prompt if the user enters nothing for a required field.

---

**`agile_stance`**

> `agile_stance` controls how strictly jira-workflow enforces Jira hygiene when you
> start or complete issues:
> - **pragmatic** — surfaces gaps (missing description, no story points, etc.) as
>   warnings but never blocks you. Good default for most teams.
> - **textbook** — enforces Definition of Ready and Definition of Done; blocks
>   workflows until gaps are fixed. Best for teams that want strict process.
> - **structural** — only enforces issue formatting (title, description structure);
>   relaxed about sprint and process gaps. Good for lightweight process.
>
> Current value: `[value, or pragmatic]`
>
> `[1] pragmatic  [2] textbook  [3] structural`

---

**`points_scale`**

> `points_scale` sets the story point scale used when estimating issues:
> - **tshirt** — XS / S / M / L / XL. Good for relative sizing without numeric pressure.
> - **fibonacci** — 1 / 2 / 3 / 5 / 8 / 13 / 21. Classic agile scale emphasising
>   exponential uncertainty.
> - **linear** — 1 through 10. Simple numeric scale.
> - **none** — no story points tracking.
>
> Current value: `[value, or tshirt]`
>
> `[1] tshirt  [2] fibonacci  [3] linear  [4] none`

---

**`sprint_auto_add`**

> `sprint_auto_add` controls what happens when you run `jira-start` on an issue that
> is not yet in the active sprint:
> - **false** — ask before adding the issue to the sprint (safe default).
> - **true** — silently add the issue to the active sprint without prompting.
>
> Current value: `[value, or false]`
>
> `[1] false  [2] true`

---

**`branch_excludes`**

Show the current list (or the defaults `["main", "master"]` if no file exists):

> `branch_excludes` lists branch names and glob patterns that are completely ignored by
> all jira-workflow hooks — commit validation, branch detection, and the context monitor.
> Branches matching any pattern skip all checks. Standard glob syntax applies
> (`*` matches anything, `?` matches one character).
>
> Current list:
> ```
> [one entry per line]
> ```
>
> `[1] Keep as-is  [2] Reset to defaults (main, master)  [3] Edit manually`

If [3]: ask the user to describe changes in free-text (e.g. "add develop, remove master").
Apply the changes and show the result:

> Updated list:
> ```
> [new list, one entry per line]
> ```
>
> `[1] Confirm  [2] Edit again`

---

**`github_repo`** (optional)

> `github_repo` is the URL of this project's GitHub repository. Used by `jira-pr` to
> link pull requests to Jira issues. Leave blank to skip.
>
> Current value: `[value, or none]`

Accept free-text input (URL) or empty to skip.

---

After all fields are collected, show a confirmation before writing:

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

### Table Mode

Read the current file values (or use defaults). Display a table:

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

Then:

```
[1] Make changes   [2] Looks good, save it
```

If [1]: accept free-text changes ("set agile_stance to textbook, add develop to
branch_excludes"). Apply them, show the updated table, and present the picker again.
Repeat until [2].

### Write

Write `.jira-workflow.json` using the Write tool. Report which fields changed vs stayed
the same. On first run, report all fields as newly set.

## Step 4 — Configure Local Config (`.jira-workflow.local.json`)

Use the same mode chosen in Step 2. Do not ask again.

### If `.jira-workflow.local.json` does not exist

Go straight into the config flow below (same as a new file). Do not ask whether to create it.

### If `.jira-workflow.local.json` exists

Present:

```
Found existing .jira-workflow.local.json.

[1] Update local config   [2] Skip
```

If [2]: skip to Step 5.

### Interactive Mode

---

**`user_prefix`**

> `user_prefix` is your personal prefix for branch names. When you run `jira-start`,
> branches are named `<user_prefix>/PROJ-123-short-desc`. Leave blank for no prefix.
>
> Current value: `[value, or none]`

Accept free-text input or empty to skip.

---

**Override a shared setting?**

> You can override any shared `.jira-workflow.json` value in your local file. Local
> values always win. Useful if you prefer a stricter or looser `agile_stance` than your
> team default, for example.
>
> `[1] No overrides  [2] Override agile_stance  [3] Override points_scale  [4] Override sprint_auto_add`

If an override is chosen, present the same picker and explanation from Step 3 for that
field.

---

Show a confirmation summary before writing:

```
Ready to write .jira-workflow.local.json:

  user_prefix:  [value or (none)]
  [any overrides listed here]

[1] Save  [2] Go back and edit
```

### Table Mode

Show current local file values (or empty defaults) with one-line descriptions:

```
Field            Current/Default    Description
────────────────────────────────────────────────────────────────────
user_prefix      (none)             Your branch name prefix
agile_stance     (inherited)        Override team agile_stance
points_scale     (inherited)        Override team points_scale
sprint_auto_add  (inherited)        Override team sprint_auto_add
```

Then:

```
[1] Make changes   [2] Looks good, save it
```

Accept free-text changes, apply, show the updated table, confirm before writing.

### Write

Write `.jira-workflow.local.json` using the Write tool. Report what was set.

## Step 5 — Gitignore Check

Run:

```bash
root="${CLAUDE_PROJECT_DIR:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
[ -f "$root/.gitignore" ] && echo "gitignore:exists" || echo "gitignore:missing"
grep -q "\.jira-workflow\.local\.json" "$root/.gitignore" 2>/dev/null \
  && echo "covered:yes" || echo "covered:no"
```

**Case 1 — Already covered:** Report "`.jira-workflow.local.json` is already in your `.gitignore`." No action needed.

**Case 2 — `.gitignore` exists but entry is missing:**

```
.jira-workflow.local.json is not in your .gitignore.
This file contains personal settings and should not be committed.

[1] Add it to .gitignore   [2] Skip
```

If [1]: append to `.gitignore` using the Edit tool, adding after the last line:

```

# jira-workflow personal config
.jira-workflow.local.json
```

**Case 3 — No `.gitignore` at project root:**

```
No .gitignore found at your project root.
.jira-workflow.local.json should not be committed.

[1] Create .gitignore with this entry   [2] Skip
```

If [1]: create `.gitignore` using the Write tool:

```
# jira-workflow personal config
.jira-workflow.local.json
```

## Step 6 — Final Summary

Print a concise summary of everything that happened:

```
jira-workflow setup complete

Files:
  .jira-workflow.json       [created | updated — N field(s) changed | unchanged]
  .jira-workflow.local.json [created | updated | skipped]
  .gitignore                [updated | created | already covered | skipped]

Changed settings:
  [field]: [old] → [new]
  (omit this section if nothing changed)
```
````

- [ ] **Step 2: Verify the file was created correctly**

```bash
ls -la /path/to/project/plugins/jira-workflow/skills/jira-setup/SKILL.md
```

Read through the file and confirm:
- Frontmatter has `name: jira-setup`, `allowed-tools` includes Write and Edit
- All 6 steps are present
- Every interactive field has an explanation paragraph before its picker line
- No open-ended questions except `jira_project`, `user_prefix`, `github_repo`, `branch_excludes` edit

- [ ] **Step 3: Commit**

```bash
git add plugins/jira-workflow/skills/jira-setup/SKILL.md
git commit -m "feat(jira-workflow): add jira-setup config skill"
```

---

### Task 9: Smoke test jira-setup in a test project

**Goal:** Manually invoke `/jira-workflow:jira-setup` in a temporary project directory to verify the skill flows correctly for both new-file and update scenarios.

**Files:**
- No file changes — this is a validation task only

**Acceptance Criteria:**
- [ ] Interactive mode: skill asks mode picker, then walks through each field with explanation, writes `.jira-workflow.json` with correct content
- [ ] Table mode: skill shows all fields with current/default values, accepts changes, writes file
- [ ] Local config: if no local file exists, goes straight to config; if file exists, asks first
- [ ] Gitignore: detects all three cases (covered, missing entry, no file) and presents correct picker
- [ ] Final summary lists all files touched

**Verify:** Check the written `.jira-workflow.json` against what was entered during the flow:

```bash
cat /tmp/test-jira-project/.jira-workflow.json
cat /tmp/test-jira-project/.jira-workflow.local.json
grep "jira-workflow" /tmp/test-jira-project/.gitignore
```

**Steps:**

- [ ] **Step 1: Create a bare test project**

```bash
mkdir -p /tmp/test-jira-project && cd /tmp/test-jira-project && git init
```

- [ ] **Step 2: Open a Claude Code session in that directory and invoke the skill**

```
/jira-workflow:jira-setup
```

Walk through the interactive flow:
- Mode: `[1] Interactive`
- `jira_project`: `SMOKE`
- `agile_stance`: `[1] pragmatic`
- `points_scale`: `[2] fibonacci`
- `sprint_auto_add`: `[1] false`
- `branch_excludes`: `[1] Keep as-is`
- `github_repo`: (empty)
- Confirm: `[1] Save`
- Local config (no file exists — should go straight in): `user_prefix`: `testuser`, no overrides, Save
- Gitignore: no `.gitignore` exists → `[1] Create .gitignore with this entry`

- [ ] **Step 3: Verify outputs**

```bash
cat /tmp/test-jira-project/.jira-workflow.json
# Expected:
# {
#   "jira_project": "SMOKE",
#   "agile_stance": "pragmatic",
#   "points_scale": "fibonacci",
#   "sprint_auto_add": false,
#   "branch_excludes": ["main", "master"]
# }

cat /tmp/test-jira-project/.jira-workflow.local.json
# Expected:
# {
#   "user_prefix": "testuser"
# }

cat /tmp/test-jira-project/.gitignore
# Expected to contain: .jira-workflow.local.json
```

- [ ] **Step 4: Run the skill again on the same project to verify update mode**

```
/jira-workflow:jira-setup
```

Confirm that:
- Skill reports "Found both config files"
- For local config it asks `[1] Update local config  [2] Skip` (not skipping straight to config)
- Changing a value and saving updates only that field in the JSON

- [ ] **Step 5: Clean up**

```bash
rm -rf /tmp/test-jira-project
```
