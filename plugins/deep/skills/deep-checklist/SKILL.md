---
name: deep-checklist
description: >
  Use when the user asks for "checklists for X profession", "what should a great X
  do every day", "checklist for <specific task> in X", or "daily habits checklist for X".
  Can also be invoked from deep:profession as a sub-skill.
version: 0.1.0
argument-hint: "[<profession>] [--from <profile.json>] [--task <task-name>] [--live] [--depth standard|comprehensive]"
allowed-tools: ["Bash", "Read", "Write", "WebSearch"]
---

# deep:checklist

Generate excellence checklists for a profession — daily habits and common task checklists. Write them to the profession profile JSON and a companion markdown file.

## Invocation

```
/deep:deep-checklist "Emergency Physician"
/deep:deep-checklist --from research/emergency-physician.json
/deep:deep-checklist "Emergency Physician" --task "patient handoff"
/deep:deep-checklist --from research/emergency-physician.json --task "pre-shift briefing"
```

Arguments:
- Profession name as free text, OR
- `--from <path>` — path to an existing profession profile JSON (updates checklists block only)
- `--task <task-name>` — generate a single named task checklist (added to `common_tasks`)
- `--depth standard|comprehensive`

## Step 1 — Load Config and Resolve Input

Resolve settings and locate the profile:

```bash
DC="${CLAUDE_PLUGIN_ROOT}/scripts/deep-config.sh"
DA="${CLAUDE_PLUGIN_ROOT}/scripts/deep-artifact.sh"
DEPTH=$(bash "$DC" resolve-depth "$DEPTH_FLAG")
LIVE=$(bash "$DC" resolve-live "$LIVE_FLAG")
```

If `--from` is provided:
- Set `PROFILE` to that path verbatim — it may live outside `<output_dir>`
- Read the profile JSON at that path
- Extract `profession`, `slug`, `generated_at`
- Set `REFRESH_MODE=true`

Otherwise:
- `SLUG=$(bash "$DA" slug "<profession>")`
- `PROFILE=$(bash "$DA" path profile "$SLUG")`
- Check it with `bash "$DA" check "$PROFILE"` — exit 0 prints `generated_at`,
  exit 1 is a miss, and `check` never writes
  - If found: load it and set `REFRESH_MODE=true`
  - If not found: set `REFRESH_MODE=false`

## Step 2 — Research (if REFRESH_MODE=false or new task)

For a full checklist run: research what daily excellence looks like and what common recurring tasks exist in this profession.

For `--task <task-name>`: research specifically what the best practitioners do in that task — preparation, execution, and review steps.

`WebSearch` is a deferred tool — load its schema via `ToolSearch` (`ToolSearch({query: "select:WebSearch"})`) before the first call.

If `LIVE` is `true`, run 2 targeted WebSearch queries.

## Step 3 — Generate Checklists

Produce the `checklists` block following the schema in `$CLAUDE_PLUGIN_ROOT/references/profession-profile-schema.md`.

**daily_excellence** — habits and practices that world-class practitioners do consistently:
- Standard: 5-8 items, each starting with an action verb, specific enough to act on
- Comprehensive: 8-12 items

**common_tasks** — one named sub-object per task type, each an ordered checklist:
- Standard: 2-3 task types, 5-8 items per task
- Comprehensive: 4-6 task types, 8-12 items per task

When `--task <task-name>` is provided, generate only that one task checklist and add/replace it in `common_tasks`. Do not regenerate `daily_excellence` if a profile already exists.

Example for `--task "pre-op checklist"` in a surgeon profile:
```json
{
  "pre-op checklist": [
    "Confirm patient identity with two identifiers",
    "Review imaging and mark surgical site",
    "Confirm allergies and medications with anesthesia",
    "Verify consent form is signed and present",
    "Confirm availability of required instruments and implants",
    "Review prior surgical notes for anatomical variations",
    "Brief the team on anticipated challenges"
  ]
}
```

## Step 4 — Update Profile and Write Companion

If `REFRESH_MODE=false`, create the profile first. `init` writes the minimal
`profession` / `slug` / `generated_at` / `live_search_used` skeleton and
creates `<output_dir>/`:

```bash
bash "$DA" init "$PROFILE" "<profession>" "$SLUG" "$LIVE"
```

With `--task`, land the single task. `put-task` merges one entry into
`checklists.common_tasks` and leaves `daily_excellence` and the other tasks
alone:

```bash
bash "$DA" put-task "$PROFILE" "<task-name>" "$TASK_STEPS_JSON"
```

Without `--task`, replace the whole block. `put-block` preserves every sibling
block, so a persona or blueprint section written by another skill survives:

```bash
bash "$DA" put-block "$PROFILE" checklists "$CHECKLISTS_JSON"
```

Then write the companion at `$(bash "$DA" path checklists "$SLUG")` following
section structure from `$CLAUDE_PLUGIN_ROOT/references/output-formats.md`:

```markdown
# <Profession> — Excellence Checklists

> Generated: YYYY-MM-DD | Depth: standard|comprehensive | Live search: yes|no

## Daily Excellence

- [ ] <habit>
- [ ] ...

## <Task Name>

- [ ] <step>
- [ ] ...
```

## Step 5 — Terminal Summary

Print:

```
Checklists generated: <profession>
  Daily habits: N  |  Task checklists: N (<task names>)
  Saved to: <output_dir>/<slug>-checklists.md

Run deep:profession to generate the full profile (persona + blueprint).
```
