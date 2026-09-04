---
name: deep-profession
description: >
  Use when the user asks to "research the X profession", "what does it take to be a
  world-class X", "fully profile the X profession", "give me everything on becoming a
  great X", or "deep dive on the X career". Orchestrates persona, blueprint, and checklist
  generation to produce a complete profession profile.
version: 0.1.0
argument-hint: "<profession> [--live] [--depth standard|comprehensive] [--in-workflow] [--refresh]"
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
- `--in-workflow` — this run is a stage of `deep:deep-workflow`. Suppresses the
  cache prompt in Step 2 and the scaffold offer in Step 6, and prints the
  artifact path as the final line so the workflow can record it. Not meant to be
  passed by hand.
- `--refresh` — regenerate even when a cached profile exists. Accepted and
  ignored under `--in-workflow`, where this skill always regenerates; without
  `--in-workflow`, Step 2's prompt already offers a refresh. It is kept so one
  flag means the same thing to both research skills.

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
never writes.

**Under `--in-workflow`, do not prompt, and do not short-circuit on the cache.**
Proceed and generate, whether or not `check` exited 0, and whether or not
`--refresh` was passed. Every block is regenerated, so a partial profile comes
back complete.

The cache decision belongs entirely to the workflow, which asked before
invoking this skill and checked more than existence: for a profession it also
requires the profile to carry `persona`, `blueprint`, and `checklists`. A
`check`-only short-circuit here would defeat that. `check` exits 0 on any file
that exists and parses, so a profile left by a standalone `deep:deep-persona`
run — persona, no blueprint, no checklists — would satisfy it. The workflow
correctly calls that a **miss** and invokes this skill to fill the gaps; if this
skill then answered "using cached profile" and skipped to Step 6, it would print
an `ARTIFACT:` line for a gutted profile, the workflow would record it `done`,
and a component would be generated from it with no error anywhere.

When the workflow means "use what is on disk", it does not invoke this skill at
all — it records the existing artifact itself. So a cache hit here is either
irrelevant or a partial profile that must be filled.

Without `--in-workflow`, show the standalone prompt on a hit:

```
Found existing profile for "<profession>" (generated YYYY-MM-DD).
○  Use cached profile
○  Refresh full profile (regenerate all sections)
○  Refresh specific sections only
○  Cancel
```

If "Use cached": skip to Step 6 (terminal summary).
If "Refresh specific sections": ask which sections to regenerate — persona /
blueprint / checklists — then skip the others in Step 5.
If "Refresh full profile": proceed normally, overwriting all sections.

"Refresh specific sections only" has no `--in-workflow` equivalent, by design:
the workflow's pre-gate is kind-agnostic and offers two choices. Inside a run,
the review gate's "Regenerate this artifact" is the full-refresh path; a user who
wants section-level control invokes this skill directly.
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
```

**Under `--in-workflow`, stop here** — the workflow owns the scaffold decision at
its own final gate. Print one more line, exactly this shape, as the last thing
the skill outputs:

```
ARTIFACT: <path>
```

`<path>` is the **absolute** path `bash "$DA" path profile "$SLUG"` printed in
Step 2 — not a `<output_dir>/...` string assembled by hand. `output_dir` may be
configured relative or absolute, so a hand-built path is sometimes repo-relative
and sometimes not, and the reader cannot tell which it got.

The workflow reads that line to record the artifact, and `mark` relativizes it.
Invoking a skill returns no value, so the path travels through the conversation.

Without `--in-workflow`, offer the scaffold:

```
Want to scaffold a plugin component from this profile?
○  Run deep:deep-generate --from <path>
○  No thanks
```

If the user selects the first option, invoke `deep:deep-generate` with
`--from <path>`, where `<path>` is what `bash "$DA" path profile "$SLUG"`
printed.
