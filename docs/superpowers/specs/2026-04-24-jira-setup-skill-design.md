# jira-setup Skill Design

**Date:** 2026-04-24
**Plugin:** jira-workflow
**Skill name:** `jira-setup`
**Invocation:** `/jira-workflow:jira-setup`

---

## Overview

A single entry point for configuring the jira-workflow plugin in a consuming project. Handles first-time setup and updates to existing config. No arguments required — the skill auto-detects init vs update based on file existence.

**Allowed tools:** `Bash`, `Read`, `Write`, `Edit`

---

## Flow Summary

1. Detect existing config files at the project root
2. User picks mode (interactive or table)
3. Configure shared config (`.jira-workflow.json`)
4. Configure local config (`.jira-workflow.local.json`)
5. Check and offer to fix `.gitignore`
6. Print final summary of all changes

---

## Section 1: Detection

Resolve the project root using `CLAUDE_PROJECT_DIR` → `git rev-parse --show-toplevel` → `PWD`. Check for the existence of both config files and report findings to the user:

- "Found existing `.jira-workflow.json`. No `.jira-workflow.local.json`."
- "No config files found — starting fresh."
- "Found both config files."

---

## Section 2: Mode Selection

Ask the user to pick a configuration mode (applies to both shared and local config):

```
How would you like to configure?
[1] Interactive — ask about each setting one at a time, with explanations
[2] Table — show all current/default values; tell me what to change
```

The chosen mode is used for both shared and local config. Not re-asked.

---

## Section 3: Shared Config (`.jira-workflow.json`)

### Interactive mode

Walk through each field in order. Before each picker, explain the option in plain language. Current value (or default) is shown as the suggestion.

**Field order and picker definitions:**

**`jira_project`** — free-text entry (project key, e.g. `MYPROJ`). Cannot be a picker since values are project-specific.

**`agile_stance`**
> Controls how strictly the plugin enforces Jira hygiene:
> - **pragmatic** — surfaces gaps as warnings, never blocks you (default)
> - **textbook** — enforces DoR/DoD; blocks workflows until gaps are fixed
> - **structural** — only enforces formatting, relaxed about process
>
> `[1] pragmatic  [2] textbook  [3] structural`

**`points_scale`**
> The story point scale used when estimating issues:
> - **tshirt** — XS/S/M/L/XL (default)
> - **fibonacci** — 1/2/3/5/8/13/21
> - **linear** — 1/2/3/4/5/6/7/8/9/10
> - **none** — no points tracking
>
> `[1] tshirt  [2] fibonacci  [3] linear  [4] none`

**`sprint_auto_add`**
> Whether to automatically add issues to the active sprint when running `jira-start`:
> - **false** — prompt before adding (default)
> - **true** — add silently without prompting
>
> `[1] false  [2] true`

**`branch_excludes`**
> Show the current list of excluded branch patterns. Branches matching these globs are ignored by all hooks (commit validation, branch detection, context monitor).
>
> `[1] Keep as-is  [2] Reset to defaults (main, master)  [3] Edit manually`
>
> If [3]: display the current array, then accept free-text input ("add develop, remove master"). Claude applies the changes and shows the resulting list for confirmation before writing.

**`github_repo`** — free-text entry (optional URL, e.g. `https://github.com/org/repo`).

### Table mode

Display all fields with current/default values and a one-line description of each. Then present:

```
[1] Make changes   [2] Looks good, save it
```

If [1], user specifies changes in free-form text; Claude applies them and shows an updated table for confirmation before writing.

### Write step

After all fields are confirmed, write `.jira-workflow.json`. Report what changed vs what stayed the same.

---

## Section 4: Local Config (`.jira-workflow.local.json`)

The same mode (interactive or table) chosen in Section 2 applies. Not re-asked.

### If file does not exist

Go straight into the config picker for the local file (same flow as a new shared config).

### If file exists

Ask first:
```
[1] Update local config   [2] Skip
```

Then proceed with the chosen mode.

### Interactive mode

**`user_prefix`** — free-text entry.
> Your personal prefix for branch names. For example, `jsmith` produces branches like `jsmith/PROJ-123-short-desc`. Leave blank to use no prefix.

**Override any shared setting?**
> Local values always win over shared config. You can override any shared key here for your personal workflow.
>
> `[1] No overrides  [2] Override agile_stance  [3] Override points_scale  [4] Override sprint_auto_add`

If an override is chosen, present the same picker and explanation as in the shared config flow for that field.

### Table mode

Show all current local file values (or empty defaults) with one-line descriptions. Then:
```
[1] Make changes   [2] Looks good, save it
```

### Write step

After confirmation, write `.jira-workflow.local.json`.

---

## Section 5: Gitignore Check

After both config files are handled, check whether `.jira-workflow.local.json` is covered by the project's `.gitignore` at the project root.

**Case 1 — Already ignored:** Confirm silently. No prompt.

**Case 2 — `.gitignore` exists but doesn't cover the local file:**
```
.jira-workflow.local.json is not in your .gitignore.
This file contains personal settings and should not be committed.

[1] Add it to .gitignore   [2] Skip
```
If [1]: append `.jira-workflow.local.json` to the end of `.gitignore` with the comment `# jira-workflow personal config`.

**Case 3 — No `.gitignore` exists:**
```
No .gitignore found at project root.
.jira-workflow.local.json should not be committed.

[1] Create a .gitignore with this entry   [2] Skip
```

---

## Section 6: Final Summary

Print a concise summary of everything created or modified:
- Which files were created vs updated
- Which fields changed (old → new)
- Whether `.gitignore` was modified
- Any files skipped

---

## Key Constraints

- All user-facing questions use numbered pickers — no open-ended prompts (except free-text fields like `jira_project`, `user_prefix`, `github_repo`, and `branch_excludes` manual edit)
- Interactive mode always explains each option before presenting the picker
- Table mode uses one-line descriptions — no explanation paragraphs
- No file is written without user confirmation
- `.gitignore` is never modified without user approval
