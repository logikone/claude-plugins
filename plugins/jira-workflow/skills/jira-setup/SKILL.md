---
name: jira-setup
description: >
  Use when the user wants to set up or update jira-workflow configuration for the current
  project. Triggers on: "set up jira-workflow", "configure jira plugin", "create jira config",
  "update jira settings", "init jira-workflow", or "make sure local config is gitignored".
version: 0.1.0
argument-hint: ""
allowed-tools: ["Bash", "Read", "Write", "Edit"]
---

# Jira Setup

Configure the jira-workflow plugin for the current project. Creates or updates
`.jira-workflow.json` (shared, committed) and `.jira-workflow.local.json` (personal,
gitignored). Run this anytime — it handles both first-time setup and updates to existing
config.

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

If a file exists, read its current values with the Read tool. Use those values as
pre-selected defaults in all pickers.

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

Walk through each field in order. Show a short explanation, then the current value
(from the file, or the default), then the picker.

---

**`jira_project`** (required)

> Your Jira project key — the uppercase prefix on all your issues (e.g. `MYPROJ`, `ACME`,
> `PLAT`).
>
> Current value: `[value, or none if new]`

Accept free-text input. Re-prompt if the user leaves this required field empty.

---

**`agile_stance`**

> Controls how strictly jira-workflow enforces Jira hygiene when you start or complete
> issues:
> - **pragmatic** — warns on gaps (missing description, no story points, etc.) but never
>   blocks you. Default for most teams.
> - **textbook** — enforces Definition of Ready and Definition of Done; blocks workflows
>   until gaps are fixed. For teams that want strict process.
> - **structural** — enforces issue formatting only (title, description structure);
>   relaxed on sprint and process gaps. For lightweight process.
>
> Current value: `[value, or pragmatic]`
>
> `[1] pragmatic  [2] textbook  [3] structural`

---

**`points_scale`**

> Sets the story point scale used to estimate issues:
> - **tshirt** — XS / S / M / L / XL. Relative sizing without numeric pressure.
> - **fibonacci** — 1 / 2 / 3 / 5 / 8 / 13 / 21. Classic agile scale for uncertainty.
> - **linear** — 1 through 10. Simple numeric scale.
> - **none** — no story point tracking.
>
> Current value: `[value, or tshirt]`
>
> `[1] tshirt  [2] fibonacci  [3] linear  [4] none`

---

**`sprint_auto_add`**

> Controls what happens when you run `jira-start` on an issue not yet in the active
> sprint:
> - **false** — ask before adding the issue to the sprint (safe default).
> - **true** — add the issue to the active sprint without asking.
>
> Current value: `[value, or false]`
>
> `[1] false  [2] true`

---

**`branch_excludes`**

Show the current list (or the defaults `["main", "master"]` if no file exists):

> Branch names and glob patterns that all jira-workflow hooks ignore — commit
> validation, branch detection, and the context monitor. Branches matching any pattern
> skip all checks. Standard glob syntax applies (`*` matches anything, `?` matches one
> character).
>
> Current list:
> ```
> [one entry per line]
> ```
>
> `[1] Keep as-is  [2] Reset to defaults (main, master)  [3] Edit manually`

If [3]: ask the user to describe the changes in free text (e.g. "add develop, remove
master"). Apply the changes and show the result:

> Updated list:
> ```
> [new list, one entry per line]
> ```
>
> `[1] Confirm  [2] Edit again`

---

**`github_repo`** (optional)

> URL of this project's GitHub repository. Used by `jira-routine` for remote agent git
> context. Leave blank to skip.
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

Read the current file values (or use defaults). Show a table:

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

Write `.jira-workflow.json` with the Write tool. Report which fields changed and which
stayed the same. On first run, report all fields as newly set.

## Step 4 — Configure Local Config (`.jira-workflow.local.json`)

Use the mode chosen in Step 2. Do not ask again.

### If `.jira-workflow.local.json` does not exist

Go straight into the config flow below, same as for a new file. Do not ask whether to
create it.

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

> Your personal prefix for branch names. When you run `jira-start`, branches are named
> `<user_prefix>/PROJ-123-short-desc`. Leave blank for no prefix.
>
> Current value: `[value, or none]`

Accept free-text input or empty to skip.

---

**Override a shared setting?**

> You can override any shared `.jira-workflow.json` value here. Local values always win.
> Useful if you want a stricter or looser `agile_stance` than your team default.
>
> `[1] No overrides  [2] Override agile_stance  [3] Override points_scale  [4] Override sprint_auto_add`

If the user picks an override, show the same picker and explanation used in Step 3 for
that field.

---

Show a confirmation summary before writing:

```
Ready to write .jira-workflow.local.json:

  user_prefix:  [value or (none)]
  [any overrides listed here]

[1] Save  [2] Go back and edit
```

### Table Mode

Show the current local file values (or empty defaults) with one-line descriptions:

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

Accept free-text changes, apply them, show the updated table, and confirm before
writing.

### Write

Write `.jira-workflow.local.json` with the Write tool. Report what was set.

## Step 5 — Gitignore Check

Run:

```bash
root="${CLAUDE_PROJECT_DIR:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
[ -f "$root/.gitignore" ] && echo "gitignore:exists" || echo "gitignore:missing"
grep -q "\.jira-workflow\.local\.json" "$root/.gitignore" 2>/dev/null \
  && echo "covered:yes" || echo "covered:no"
```

**Case 1 — Already covered:** Report "`.jira-workflow.local.json` is already in your
`.gitignore`." No action needed.

**Case 2 — `.gitignore` exists but the entry is missing:**

```
.jira-workflow.local.json is not in your .gitignore.
This file contains personal settings and should not be committed.

[1] Add it to .gitignore   [2] Skip
```

If [1]: append to `.gitignore` with the Edit tool, adding after the last line:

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

If [1]: create `.gitignore` with the Write tool:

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
</content>
