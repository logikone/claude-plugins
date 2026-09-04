---
name: deep-blueprint
description: >
  Use when the user asks for "a roadmap to become a great X", "how do I get to world-class
  in X", "blueprint for success as an X", "career phases of a top X", or "what does the
  path to mastery look like for X". Can also be invoked from deep:profession as a sub-skill.
version: 0.1.0
argument-hint: "[<profession>] [--from <profile.json>] [--live] [--depth standard|comprehensive]"
allowed-tools: ["Bash", "Read", "Write", "WebSearch"]
---

# deep:blueprint

Generate a structured blueprint for becoming world-class in a profession — career phases, key inflection points, and common failure modes. Write it to the profession profile JSON and a companion markdown file.

## Invocation

```
/deep:deep-blueprint "Product Manager"
/deep:deep-blueprint --from research/product-manager.json
/deep:deep-blueprint "Product Manager" --depth comprehensive
```

Arguments:
- Profession name as free text, OR
- `--from <path>` — path to an existing profession profile JSON (updates blueprint block only)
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

## Step 2 — Research (if REFRESH_MODE=false)

Conduct minimal research sufficient to build the blueprint:
- What are the typical career phases in this profession?
- What are the moments that separate good practitioners from great ones?
- How do capable practitioners typically stall or plateau?

`WebSearch` is a deferred tool — load its schema via `ToolSearch` (`ToolSearch({query: "select:WebSearch"})`) before the first call.

If `LIVE` is `true`, run 2 targeted WebSearch queries.

## Step 3 — Generate Blueprint

Produce the `blueprint` block following the schema in `$CLAUDE_PLUGIN_ROOT/references/profession-profile-schema.md`:

**Standard depth (3-4 phases):**
```json
{
  "phases": [
    {
      "phase": "<phase name>",
      "description": "<2-3 sentences: what this phase is about and what distinguishes someone in it>",
      "goals": ["<3-5 concrete goals for this phase>"],
      "duration": "<approximate time range, e.g., '2-4 years'>"
    }
  ],
  "key_inflection_points": ["<4-6 specific moments/achievements that mark a step-change in capability>"],
  "common_failure_modes": ["<4-6 specific ways capable practitioners stall — concrete, not generic>"]
}
```

**Comprehensive depth (5-6 phases):**
Same structure, 5-6 phases, 6-8 inflection points, 6-8 failure modes.

Inflection points and failure modes must be specific to the profession — not generic productivity advice.

## Step 4 — Update Profile and Write Companion

If `REFRESH_MODE=false`, create the profile first. `init` writes the minimal
`profession` / `slug` / `generated_at` / `live_search_used` skeleton and
creates `<output_dir>/`:

```bash
bash "$DA" init "$PROFILE" "<profession>" "$SLUG" "$LIVE"
```

In both cases, land the block. `put-block` replaces only `blueprint` and
preserves every sibling block, so a persona or checklists section written by
another skill survives:

```bash
bash "$DA" put-block "$PROFILE" blueprint "$BLUEPRINT_JSON"
```

Then write the companion at `$(bash "$DA" path blueprint "$SLUG")` following
section structure from `$CLAUDE_PLUGIN_ROOT/references/output-formats.md`:

```markdown
# <Profession> — Blueprint for World-Class Performance

> Generated: YYYY-MM-DD | Depth: standard|comprehensive | Live search: yes|no

## Career Phases

### Phase 1: <Phase Name> (~<duration>)

<description>

**Goals:**
- <goal>
- ...

### Phase 2: ...

## Key Inflection Points

These are the moments that mark a step-change in capability:

- <inflection point>
- ...

## Common Failure Modes

How capable practitioners stall:

- <failure mode>
- ...
```

## Step 5 — Terminal Summary

Print:

```
Blueprint generated: <profession>
  Phases: N  |  Inflection points: N  |  Failure modes: N
  Saved to: <output_dir>/<slug>-blueprint.md

Run deep:profession to generate the full profile (persona + checklists).
```
