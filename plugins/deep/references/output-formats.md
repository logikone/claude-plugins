# Output Formats

## Directory Layout

Every research artifact lands under `<output_dir>` (default: `research`), relative to the project root.

```
<output_dir>/
  <profession-slug>.json                  # profession profile
  <profession-slug>-persona.md            # persona companion
  <profession-slug>-blueprint.md          # blueprint companion
  <profession-slug>-checklists.md         # checklists companion
  research/
    <topic-slug>.json                     # research report
    <topic-slug>.md                       # report companion markdown
```

## Config Loading

Read every setting through `deep-config.sh`, which merges `deep.json` with
`deep.local.json` (local wins) and resolves both from the project root. See
`$CLAUDE_PLUGIN_ROOT/references/helper-scripts.md` for the full contract.

```bash
OUTPUT_DIR=$(bash "${CLAUDE_PLUGIN_ROOT}/scripts/deep-config.sh" output-dir)
DEPTH=$(bash "${CLAUDE_PLUGIN_ROOT}/scripts/deep-config.sh" resolve-depth "$DEPTH_FLAG")
LIVE=$(bash "${CLAUDE_PLUGIN_ROOT}/scripts/deep-config.sh" resolve-live "$LIVE_FLAG")
```

Pass an empty string for a flag the user did not give. `resolve-depth` exits 2
on a value other than `standard` or `comprehensive`.

## Companion Markdown Format

### Profession Companion Files

Start each companion file with `# <Profession> — <Section Title>`. Include the metadata line `> Generated: YYYY-MM-DD | Depth: standard|comprehensive | Live search: yes|no`. Use human-readable prose and lists, not raw JSON.

**`<slug>-persona.md` sections:**
1. `## The Archetype: <Archetype Name>` — mindset paragraph
2. `## Character Traits` — bullet list of traits
3. `## Daily Habits` — bullet list of concrete habits
4. `## Mental Models` — bullet list with bold model name and description

**`<slug>-blueprint.md` sections:**
1. `## Career Phases` — one H3 per phase with description, goals list, and duration
2. `## Key Inflection Points` — bullet list
3. `## Common Failure Modes` — bullet list

**`<slug>-checklists.md` sections:**
1. `## Daily Excellence` — checkbox list (`- [ ]`) of habits
2. One `## <Task Name>` section per entry in `common_tasks` — checkbox list of steps

### Research Report Companion

`<slug>.md`:
- Start with `# <Topic>`
- Include `> Generated: YYYY-MM-DD | Depth: standard|comprehensive | Live search: yes|no`
- Sections: Summary, Key Findings (numbered list), Subtopics (one H2 per subtopic), Implications, Open Questions, Sources

## Caching Behavior

Before generating, check the target path:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/deep-artifact.sh" check "$TARGET"
```

Exit 0 prints the artifact's `generated_at`; exit 1 is a miss. `check` never
writes. On a hit, offer:

```
Found existing <type> for "<name>" (generated YYYY-MM-DD).
○  Use cached
○  Refresh (overwrite)
○  Cancel
```

On refresh, overwrite both the JSON and all companion markdown files.
