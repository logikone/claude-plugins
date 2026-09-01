---
name: deep-persona
description: >
  Use when the user asks to "create a persona for X profession", "what does a world-class
  X look like", "describe the archetype of a great X", or "build a persona for X".
  Can also be invoked from deep:profession as a sub-skill.
version: 0.1.0
argument-hint: "[<profession>] [--from <profile.json>] [--live] [--depth standard|comprehensive]"
allowed-tools: ["Bash", "Read", "Write", "WebSearch"]
---

# deep:persona

Generates a world-class persona for a profession — archetype name, character traits, mindset, daily habits, and mental models. Writes to the profession profile JSON and a companion markdown file.

## Invocation

```
/deep:deep-persona "Neurosurgeon"
/deep:deep-persona --from research/neurosurgeon.json
/deep:deep-persona "Neurosurgeon" --depth comprehensive
```

Arguments:
- Profession name as free text, OR
- `--from <path>` — path to an existing profession profile JSON (updates persona block only)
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
  - If found: load it and set `REFRESH_MODE=true` (persona regeneration)
  - If not found: set `REFRESH_MODE=false` (new minimal profile)

## Step 2 — Research (if REFRESH_MODE=false)

Conduct minimal profession research sufficient to build the persona:
- What is world-class performance in this profession?
- What mindset and habits separate top practitioners?
- What mental models are central to excellence in this field?

`WebSearch` is a deferred tool — load its schema via `ToolSearch` (`ToolSearch({query: "select:WebSearch"})`) before the first call.

If `LIVE` is `true`, run 2 targeted WebSearch queries to enrich.

## Step 3 — Generate Persona

Produce the `persona` block following the schema in `$CLAUDE_PLUGIN_ROOT/references/profession-profile-schema.md`:

```json
{
  "name": "<Archetype Name — evocative, memorable, 2-4 words>",
  "traits": ["<5-7 specific character traits, not generic like 'smart' or 'hardworking'>"],
  "mindset": "<2-3 sentences: core mental orientation, how they approach uncertainty, failure, and growth>",
  "daily_habits": ["<5-7 specific habits — concrete enough to act on, not vague>"],
  "mental_models": ["<4-6 named mental models or frameworks: e.g., 'First Principles Thinking', 'Pre-mortem Analysis'>"]
}
```

**Standard depth:** 5-7 traits, 5-7 habits, 4-6 mental models.
**Comprehensive depth:** 8-10 traits, 8-12 habits, 6-8 mental models with a brief explanation for each.

## Step 4 — Update Profile and Write Companion

If `REFRESH_MODE=false`, create the profile first. `init` writes the minimal
`profession` / `slug` / `generated_at` / `live_search_used` skeleton and
creates `<output_dir>/`:

```bash
bash "$DA" init "$PROFILE" "<profession>" "$SLUG" "$LIVE"
```

In both cases, land the block. `put-block` replaces only `persona` and
preserves every sibling block, so a blueprint or checklists section written by
another skill survives:

```bash
bash "$DA" put-block "$PROFILE" persona "$PERSONA_JSON"
```

Then write the companion at `$(bash "$DA" path persona "$SLUG")` following
section structure from `$CLAUDE_PLUGIN_ROOT/references/output-formats.md`:

```markdown
# <Profession> — World-Class Persona

> Generated: YYYY-MM-DD | Depth: standard|comprehensive | Live search: yes|no

## The Archetype: <Archetype Name>

<mindset paragraph>

## Character Traits

- <trait>
- ...

## Daily Habits

- <habit>
- ...

## Mental Models

- **<Model Name>** — <brief description if comprehensive>
- ...
```

## Step 5 — Terminal Summary

Print:

```
Persona generated: <Archetype Name>
  Profession: <profession>
  Traits: N  |  Habits: N  |  Mental models: N
  Saved to: <output_dir>/<slug>-persona.md

Run deep:profession to generate the full profile (blueprint + checklists).
```
