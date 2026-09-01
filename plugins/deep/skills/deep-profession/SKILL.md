---
name: deep-profession
description: >
  Use when the user asks to "research the X profession", "what does it take to be a
  world-class X", "fully profile the X profession", "give me everything on becoming a
  great X", or "deep dive on the X career". Orchestrates persona, blueprint, and checklist
  generation to produce a complete profession profile.
version: 0.1.0
argument-hint: "<profession> [--live] [--depth standard|comprehensive]"
allowed-tools: ["Bash", "Read", "Write", "WebSearch"]
---

# deep:profession

Orchestrates a full profession research session. Builds a complete profession profile JSON — including summary, core competencies, career phases, persona, blueprint, and checklists — and writes companion markdown files for each section.

## Invocation

```
/deep:deep-profession "Software Architect"
/deep:deep-profession "Trauma Surgeon" --live
/deep:deep-profession "Venture Capitalist" --depth comprehensive
```

Arguments:
- Required: profession name as free text
- `--live` — augment with live web search
- `--depth standard|comprehensive`

## Step 1 — Load Config

Resolve settings. Pass an empty string for a flag the user did not give;
`resolve-depth` exits 2 on anything but `standard` or `comprehensive`:

```bash
DC="${CLAUDE_PLUGIN_ROOT}/scripts/deep-config.sh"
OUTPUT_DIR=$(bash "$DC" output-dir)
DEPTH=$(bash "$DC" resolve-depth "$DEPTH_FLAG")
LIVE=$(bash "$DC" resolve-live "$LIVE_FLAG")
```

## Step 2 — Derive Slug and Check Cache

```bash
DA="${CLAUDE_PLUGIN_ROOT}/scripts/deep-artifact.sh"
SLUG=$(bash "$DA" slug "<profession>")
PROFILE=$(bash "$DA" path profile "$SLUG")
bash "$DA" check "$PROFILE"
```

`check` exits 0 and prints `generated_at` on a hit, exits 1 on a miss, and
never writes. On a hit, show:

```
Found existing profile for "<profession>" (generated YYYY-MM-DD).
○  Use cached profile
○  Refresh full profile (regenerate all sections)
○  Refresh specific sections only
○  Cancel
```

If "Use cached": skip to Step 6 (terminal summary).
If "Refresh specific sections": ask which sections to regenerate — persona / blueprint / checklists — then skip the others in Step 5.
If "Refresh full profile": proceed normally, overwriting all sections.
If "Cancel": stop.

## Step 3 — Research Foundation

Conduct foundational research about this profession. This shared context informs all sub-skill steps:

1. **Summary** (1 paragraph): what practitioners do, the domain, why it matters
2. **World-class definition** (1 paragraph): what separates top 1% from competent practitioners — focus on mindset, judgment, and impact, not just technical skill
3. **Core competencies** following depth guidelines from `$CLAUDE_PLUGIN_ROOT/references/profession-profile-schema.md`:
   - Each competency: `name`, `description` (2-3 sentences), `weight` (critical / important / supporting)
4. **Knowledge domains** (5-10 domain names for standard; 10-15 for comprehensive)
5. **Career phases** following depth guidelines from the schema (3-4 for standard, 5-6 for comprehensive):
   - Each phase: `phase`, `years`, `focus`, `milestones` (concrete achievements)

`WebSearch` is a deferred tool — load its schema via `ToolSearch` (`ToolSearch({query: "select:WebSearch"})`) before the first call.

If `--live`: run 3-5 targeted WebSearch queries before synthesizing. Record sources in `sources[]`.

## Step 4 — Build and Write Base Profile

Construct the profile JSON following all field names in `$CLAUDE_PLUGIN_ROOT/references/profession-profile-schema.md`. Populate all top-level fields except `persona`, `blueprint`, and `checklists` (those are filled in Step 5).

Write it — `write` creates `<output_dir>/` if needed and writes atomically:

```bash
bash "$DA" write "$PROFILE" "$PROFILE_JSON"
```

If refreshing specific sections only, use `merge` instead. `write` replaces
the whole file and would drop the very blocks the user chose to keep; `merge`
overwrites just the foundational keys and leaves `persona`, `blueprint`, and
`checklists` untouched:

```bash
bash "$DA" merge "$PROFILE" "$FOUNDATION_JSON"
```

## Step 5 — Generate Sub-Skill Sections

Run each sub-skill section in sequence. `put-block` replaces one block and
preserves every sibling, so each section lands without disturbing the others:

```bash
bash "$DA" put-block "$PROFILE" persona "$PERSONA_JSON"
```

Print a progress line after each.

Skip any section the user chose not to refresh (from Step 2 "Refresh specific sections" flow).

### 5a. Persona

Follow the logic from `deep:persona` Step 3 (Generate Persona) and Step 4 (Update Profile and Write Companion):
- Generate the `persona` block with archetype name, traits, mindset, daily_habits, mental_models
- Apply depth guidelines from `$CLAUDE_PLUGIN_ROOT/references/profession-profile-schema.md`
- `bash "$DA" put-block "$PROFILE" persona "$PERSONA_JSON"`
- Write the companion at `$(bash "$DA" path persona "$SLUG")` with section structure from `$CLAUDE_PLUGIN_ROOT/references/output-formats.md`

Print: `  ✓ Persona: The <Archetype Name>`

### 5b. Blueprint

Follow the logic from `deep:blueprint` Step 3 (Generate Blueprint) and Step 4 (Update Profile and Write Companion):
- Generate the `blueprint` block with phases, key_inflection_points, common_failure_modes
- Apply depth guidelines from the schema
- `bash "$DA" put-block "$PROFILE" blueprint "$BLUEPRINT_JSON"`
- Write the companion at `$(bash "$DA" path blueprint "$SLUG")` with section structure from `$CLAUDE_PLUGIN_ROOT/references/output-formats.md`

Print: `  ✓ Blueprint: <N> phases, <N> inflection points`

### 5c. Checklists

Follow the logic from `deep:checklist` Step 3 (Generate Checklists) and Step 4 (Update Profile and Write Companion):
- Generate the `checklists` block with daily_excellence and common_tasks
- Apply depth guidelines from the schema
- `bash "$DA" put-block "$PROFILE" checklists "$CHECKLISTS_JSON"`
- Write the companion at `$(bash "$DA" path checklists "$SLUG")` with section structure from `$CLAUDE_PLUGIN_ROOT/references/output-formats.md`

Print: `  ✓ Checklists: <N> daily habits, <N> task types`

## Step 6 — Terminal Summary

Print:

```
Profession profile complete: <profession>
  Depth: <depth>  |  Live search: <yes|no>
  Core competencies: N  |  Career phases: N
  Persona: <Archetype Name>
  Blueprint: N phases
  Checklists: N daily habits, N task types

Files written:
  <output_dir>/<slug>.json
  <output_dir>/<slug>-persona.md
  <output_dir>/<slug>-blueprint.md
  <output_dir>/<slug>-checklists.md

Want to scaffold a plugin component from this profile?
○  Run deep:generate --from <output_dir>/<slug>.json
○  No thanks
```

If the user selects the first option, invoke `deep:generate` with `--from <output_dir>/<slug>.json`.
