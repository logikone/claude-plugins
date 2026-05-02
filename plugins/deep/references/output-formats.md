# Output Formats

## Directory Layout

All outputs go under `<output_dir>` (default: `research`), relative to the project root.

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

Read `deep.json` from project root. If absent, use defaults. Merge with `deep.local.json` if present (local overrides shared).

```bash
CONFIG_FILE="deep.json"
LOCAL_CONFIG_FILE="deep.local.json"
OUTPUT_DIR="research"
DEFAULT_DEPTH="standard"
LIVE_SEARCH_DEFAULT="false"

if [[ -f "$CONFIG_FILE" ]]; then
  OUTPUT_DIR=$(python3 -c "import json; d=json.load(open('$CONFIG_FILE')); print(d.get('output_dir','research'))")
  DEFAULT_DEPTH=$(python3 -c "import json; d=json.load(open('$CONFIG_FILE')); print(d.get('default_depth','standard'))")
  LIVE_SEARCH_DEFAULT=$(python3 -c "import json; d=json.load(open('$CONFIG_FILE')); print(str(d.get('live_search_default',False)).lower())")
fi

if [[ -f "$LOCAL_CONFIG_FILE" ]]; then
  OUTPUT_DIR=$(python3 -c "import json; d=json.load(open('$LOCAL_CONFIG_FILE')); print(d.get('output_dir', '$OUTPUT_DIR'))")
  DEFAULT_DEPTH=$(python3 -c "import json; d=json.load(open('$LOCAL_CONFIG_FILE')); print(d.get('default_depth', '$DEFAULT_DEPTH'))")
  _live=$(python3 -c "import json; d=json.load(open('$LOCAL_CONFIG_FILE')); v=d.get('live_search_default'); print(str(v).lower() if v is not None else '$LIVE_SEARCH_DEFAULT')")
  LIVE_SEARCH_DEFAULT="$_live"
fi
```

## Companion Markdown Format

### Profession Companion Files

Each companion file should start with `# <Profession> — <Section Title>` and include the metadata line `> Generated: YYYY-MM-DD | Depth: standard|comprehensive | Live search: yes|no`. Use human-readable prose + lists, not raw JSON.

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

`<slug>.md` should:
- Start with `# <Topic>`
- Include `> Generated: YYYY-MM-DD | Depth: standard|comprehensive | Live search: yes|no`
- Sections: Summary, Key Findings (numbered list), Subtopics (one H2 per subtopic), Implications, Open Questions, Sources

## Caching Behavior

Before generating, check for an existing file at the target path. If found, offer:
```
Found existing <type> for "<name>" (generated YYYY-MM-DD).
○  Use cached
○  Refresh (overwrite)
○  Cancel
```

On refresh, overwrite both the JSON and all companion markdown files.
