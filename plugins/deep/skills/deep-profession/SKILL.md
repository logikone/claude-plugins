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

Load config from `deep.json` following `$CLAUDE_PLUGIN_ROOT/references/output-formats.md`.

Resolve:
- `DEPTH` = `--depth` flag, else `default_depth` from config, else `standard`
- `LIVE` = `--live` flag present, else `live_search_default` from config, else `false`

## Step 2 — Derive Slug and Check Cache

Derive slug from profession name following slug derivation rules in `$CLAUDE_PLUGIN_ROOT/references/profession-profile-schema.md`.

Check `<output_dir>/<slug>.json`. If found, read the `generated_at` field and show:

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

Write to `<output_dir>/<slug>.json`. Create `<output_dir>/` if it does not exist.

If refreshing specific sections only: read the existing profile first and merge — preserve all existing blocks and only overwrite the foundational fields.

## Step 5 — Generate Sub-Skill Sections

Run each sub-skill section in sequence. After each section is added to the profile, write the updated JSON back to `<output_dir>/<slug>.json` and print a progress line.

Skip any section the user chose not to refresh (from Step 2 "Refresh specific sections" flow).

### 5a. Persona

Follow the logic from `deep:persona` Step 3 (Generate Persona) and Step 4 (Update Profile and Write Companion):
- Generate the `persona` block with archetype name, traits, mindset, daily_habits, mental_models
- Apply depth guidelines from `$CLAUDE_PLUGIN_ROOT/references/profession-profile-schema.md`
- Write the `persona` block into the profile JSON
- Write `<output_dir>/<slug>-persona.md` with section structure from `$CLAUDE_PLUGIN_ROOT/references/output-formats.md`

Print: `  ✓ Persona: The <Archetype Name>`

### 5b. Blueprint

Follow the logic from `deep:blueprint` Step 3 (Generate Blueprint) and Step 4 (Update Profile and Write Companion):
- Generate the `blueprint` block with phases, key_inflection_points, common_failure_modes
- Apply depth guidelines from the schema
- Write the `blueprint` block into the profile JSON
- Write `<output_dir>/<slug>-blueprint.md` with section structure from `$CLAUDE_PLUGIN_ROOT/references/output-formats.md`

Print: `  ✓ Blueprint: <N> phases, <N> inflection points`

### 5c. Checklists

Follow the logic from `deep:checklist` Step 3 (Generate Checklists) and Step 4 (Update Profile and Write Companion):
- Generate the `checklists` block with daily_excellence and common_tasks
- Apply depth guidelines from the schema
- Write the `checklists` block into the profile JSON
- Write `<output_dir>/<slug>-checklists.md` with section structure from `$CLAUDE_PLUGIN_ROOT/references/output-formats.md`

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
