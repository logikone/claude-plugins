# deep Plugin Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build the `deep` plugin — a Claude Code plugin for profession research and general topic deep dives that produces structured JSON + markdown artifacts and can scaffold new agents/skills from the generated data.

**Architecture:** Option B from the design spec — a shared profession profile JSON is the central artifact. The `deep:profession` skill orchestrates `deep:persona`, `deep:blueprint`, and `deep:checklist`, each of which can also run standalone. `deep:research` handles general topics. `deep:generate` bridges saved artifacts to plugin component scaffolding.

**Tech Stack:** Markdown (SKILL.md), JSON (plugin.json, config, profile artifacts), shell (validation scripts), Claude Code plugin conventions.

---

## File Map

**Create:**
- `plugins/deep/.claude-plugin/plugin.json` — plugin manifest
- `plugins/deep/deep.example.json` — config template
- `plugins/deep/README.md` — plugin documentation
- `plugins/deep/references/profession-profile-schema.md` — canonical profession profile data model
- `plugins/deep/references/research-report-schema.md` — research report data model
- `plugins/deep/references/output-formats.md` — how artifacts are written to disk
- `plugins/deep/skills/deep-research/SKILL.md` — general topic research skill
- `plugins/deep/skills/deep-persona/SKILL.md` — world-class persona skill
- `plugins/deep/skills/deep-blueprint/SKILL.md` — blueprint for success skill
- `plugins/deep/skills/deep-checklist/SKILL.md` — checklist generation skill
- `plugins/deep/skills/deep-profession/SKILL.md` — profession orchestrator skill
- `plugins/deep/skills/deep-generate/SKILL.md` — scaffold agent/skill from profile skill
- `plugins/deep/tests/validate.sh` — JSON validity + SKILL.md frontmatter checks

**Modify:**
- `.claude-plugin/marketplace.json` — add deep plugin entry

---

## Task 1: Plugin scaffold and marketplace registration

**Files:**
- Create: `plugins/deep/.claude-plugin/plugin.json`
- Modify: `.claude-plugin/marketplace.json`

- [ ] **Step 1: Create directory structure**

```bash
mkdir -p plugins/deep/.claude-plugin
mkdir -p plugins/deep/references
mkdir -p plugins/deep/skills/deep-research
mkdir -p plugins/deep/skills/deep-persona
mkdir -p plugins/deep/skills/deep-blueprint
mkdir -p plugins/deep/skills/deep-checklist
mkdir -p plugins/deep/skills/deep-profession
mkdir -p plugins/deep/skills/deep-generate
mkdir -p plugins/deep/tests
```

- [ ] **Step 2: Write plugin.json**

Create `plugins/deep/.claude-plugin/plugin.json`:

```json
{
  "name": "deep",
  "version": "0.1.0",
  "description": "Structured profession research and general topic deep dives — produces personas, blueprints, checklists, and research reports as reusable artifacts, with scaffolding for agents and skills.",
  "author": {
    "name": "logikone",
    "email": "4296009+logikone@users.noreply.github.com"
  },
  "keywords": ["research", "profession", "persona", "blueprint", "checklist", "deep-dive"]
}
```

- [ ] **Step 3: Register in marketplace.json**

The current `marketplace.json` at `.claude-plugin/marketplace.json`:

```json
{
  "name": "logikone",
  "owner": {
    "name": "logikone",
    "email": "4296009+logikone@users.noreply.github.com"
  },
  "plugins": [
    {
      "name": "jira-workflow",
      "source": "./plugins/jira-workflow",
      "description": "Full Jira lifecycle management with Agile/Scrum best practices — issue discovery, quality gates, sprint management, and scrum master ceremonies.",
      "version": "0.1.3"
    },
    {
      "name": "docs-audit",
      "source": "./plugins/docs-audit",
      "description": "Ralph-loop convergence audit of plugin marketplace docs — flags drift, coverage gaps, and consistency issues; auto-fixes human-facing supporting docs.",
      "version": "0.1.0"
    }
  ]
}
```

Add the `deep` entry to the `plugins` array:

```json
{
  "name": "logikone",
  "owner": {
    "name": "logikone",
    "email": "4296009+logikone@users.noreply.github.com"
  },
  "plugins": [
    {
      "name": "jira-workflow",
      "source": "./plugins/jira-workflow",
      "description": "Full Jira lifecycle management with Agile/Scrum best practices — issue discovery, quality gates, sprint management, and scrum master ceremonies.",
      "version": "0.1.3"
    },
    {
      "name": "docs-audit",
      "source": "./plugins/docs-audit",
      "description": "Ralph-loop convergence audit of plugin marketplace docs — flags drift, coverage gaps, and consistency issues; auto-fixes human-facing supporting docs.",
      "version": "0.1.0"
    },
    {
      "name": "deep",
      "source": "./plugins/deep",
      "description": "Structured profession research and general topic deep dives — produces personas, blueprints, checklists, and research reports as reusable artifacts, with scaffolding for agents and skills.",
      "version": "0.1.0"
    }
  ]
}
```

- [ ] **Step 4: Verify both JSON files are valid**

```bash
python3 -m json.tool plugins/deep/.claude-plugin/plugin.json > /dev/null && echo "plugin.json OK"
python3 -m json.tool .claude-plugin/marketplace.json > /dev/null && echo "marketplace.json OK"
```

Expected output:
```
plugin.json OK
marketplace.json OK
```

- [ ] **Step 5: Commit**

```bash
git add plugins/deep/.claude-plugin/plugin.json .claude-plugin/marketplace.json
git commit -m "feat(deep): scaffold plugin and register in marketplace"
```

---

## Task 2: Reference documents

**Files:**
- Create: `plugins/deep/references/profession-profile-schema.md`
- Create: `plugins/deep/references/research-report-schema.md`
- Create: `plugins/deep/references/output-formats.md`

- [ ] **Step 1: Write profession-profile-schema.md**

Create `plugins/deep/references/profession-profile-schema.md`:

```markdown
# Profession Profile Schema

The profession profile is the central artifact of the `deep` plugin. All sub-skills read from and contribute to this file. It is written to `<output_dir>/<slug>.json`.

## Full Schema

```json
{
  "profession": "string — canonical name of the profession (e.g., 'Cardiothoracic Surgeon')",
  "slug": "string — URL-safe identifier (lowercase, hyphens). Derived: lowercase, spaces→hyphens, strip non-alphanumeric except hyphens.",
  "generated_at": "string — ISO date YYYY-MM-DD",
  "live_search_used": "boolean — true if WebSearch was called during generation",
  "summary": "string — one paragraph describing the profession: what practitioners do, the domain, and why it matters",
  "world_class_definition": "string — one paragraph distinguishing top 1% practitioners from merely competent ones. Focus on mindset, judgment, and impact, not just technical skill.",
  "core_competencies": [
    {
      "name": "string — competency name",
      "description": "string — 2-3 sentence explanation",
      "weight": "string — one of: critical | important | supporting"
    }
  ],
  "knowledge_domains": ["string — domain name"],
  "career_phases": [
    {
      "phase": "string — phase name (e.g., 'Training', 'Early Career', 'Senior Practitioner')",
      "years": "string — approximate range (e.g., '0-3', '3-10', '10+')",
      "focus": "string — what this phase is about",
      "milestones": ["string — concrete achievement or capability gained in this phase"]
    }
  ],
  "persona": {
    "name": "string — archetype name (e.g., 'The Decisive Operator', 'The Systems Thinker')",
    "traits": ["string — character trait"],
    "mindset": "string — core mental orientation: how they approach problems, uncertainty, failure",
    "daily_habits": ["string — specific habit, not vague (e.g., 'Reviews 3 peer papers per week', not 'Reads a lot')"],
    "mental_models": ["string — named mental model or framework this profession relies on"]
  },
  "blueprint": {
    "phases": [
      {
        "phase": "string — phase name",
        "description": "string — what to do and why in this phase",
        "goals": ["string — concrete goal"],
        "duration": "string — approximate time investment"
      }
    ],
    "key_inflection_points": ["string — moment or achievement that separates good from great"],
    "common_failure_modes": ["string — how capable practitioners stall or plateau"]
  },
  "checklists": {
    "daily_excellence": ["string — daily practice item"],
    "common_tasks": {
      "<task-name>": ["string — checklist item"]
    }
  },
  "sources": [
    {
      "title": "string",
      "url": "string",
      "accessed": "string — YYYY-MM-DD"
    }
  ]
}
```

## Depth Modes

| Mode | core_competencies | career_phases | persona.daily_habits | checklists.common_tasks |
|---|---|---|---|---|
| standard | 5-7 | 3-4 | 5-7 | 2-3 task types, 5-8 items each |
| comprehensive | 8-12 | 5-6 | 8-12 | 4-6 task types, 8-12 items each |

## Slug Derivation

```bash
slug=$(echo "$profession" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9]/-/g' | sed 's/--*/-/g' | sed 's/^-//' | sed 's/-$//')
```

Example: "Cardiothoracic Surgeon" → `cardiothoracic-surgeon`
```

- [ ] **Step 2: Write research-report-schema.md**

Create `plugins/deep/references/research-report-schema.md`:

```markdown
# Research Report Schema

The research report is produced by `deep:research` for general (non-profession) topics. It is written to `<output_dir>/research/<slug>.json`.

## Full Schema

```json
{
  "topic": "string — topic as provided by the user",
  "slug": "string — URL-safe identifier (same derivation rules as profession slug)",
  "generated_at": "string — ISO date YYYY-MM-DD",
  "live_search_used": "boolean",
  "summary": "string — one paragraph: what this topic is and why it matters",
  "key_findings": ["string — finding, 2-4 sentences each. Concrete, not vague."],
  "subtopics": [
    {
      "name": "string — subtopic name",
      "summary": "string — 3-5 sentence synthesis",
      "evidence_quality": "string — one of: high | medium | low",
      "evidence_note": "string — optional: why evidence_quality was rated this way"
    }
  ],
  "implications": ["string — practical implication or recommendation, 1-2 sentences"],
  "open_questions": ["string — contested or unresolved question in this space"],
  "sources": [
    {
      "title": "string",
      "url": "string",
      "accessed": "string — YYYY-MM-DD"
    }
  ]
}
```

## Depth Modes

| Mode | key_findings | subtopics | implications | open_questions |
|---|---|---|---|---|
| standard | 5-8 | 3-5 | 3-5 | 2-3 |
| comprehensive | 10-15 | 8-10 | 6-8 | 4-6 |

## Evidence Quality Rating

- **high** — well-established, multiple independent sources, peer-reviewed or industry consensus
- **medium** — reasonable evidence but contested, limited studies, or evolving field
- **low** — anecdotal, emerging, single-source, or contradictory evidence
```

- [ ] **Step 3: Write output-formats.md**

Create `plugins/deep/references/output-formats.md`:

```markdown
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
  OUTPUT_DIR=$(python3 -c "import json,sys; d=json.load(open('$CONFIG_FILE')); print(d.get('output_dir','research'))")
  DEFAULT_DEPTH=$(python3 -c "import json,sys; d=json.load(open('$CONFIG_FILE')); print(d.get('default_depth','standard'))")
  LIVE_SEARCH_DEFAULT=$(python3 -c "import json,sys; d=json.load(open('$CONFIG_FILE')); print(str(d.get('live_search_default',False)).lower())")
fi

if [[ -f "$LOCAL_CONFIG_FILE" ]]; then
  OUTPUT_DIR=$(python3 -c "import json; s=json.load(open('$LOCAL_CONFIG_FILE')); print(s.get('output_dir','$OUTPUT_DIR'))")
  DEFAULT_DEPTH=$(python3 -c "import json; s=json.load(open('$LOCAL_CONFIG_FILE')); print(s.get('default_depth','$DEFAULT_DEPTH'))")
  LIVE_SEARCH_DEFAULT=$(python3 -c "import json; s=json.load(open('$LOCAL_CONFIG_FILE')); print(str(s.get('live_search_default',$LIVE_SEARCH_DEFAULT)).lower())")
fi
```

## Companion Markdown Format

### Profession Companion Files

Each companion file (`-persona.md`, `-blueprint.md`, `-checklists.md`) should:
- Start with `# <Profession> — <Section Title>`
- Include `> Generated: YYYY-MM-DD | Depth: standard|comprehensive | Live search: yes|no`
- Be human-readable prose + lists, not raw JSON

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
```

- [ ] **Step 4: Commit**

```bash
git add plugins/deep/references/
git commit -m "feat(deep): add reference documents (schemas and output formats)"
```

---

## Task 3: Config template and README

**Files:**
- Create: `plugins/deep/deep.example.json`
- Create: `plugins/deep/README.md`

- [ ] **Step 1: Write deep.example.json**

Create `plugins/deep/deep.example.json`:

```json
{
  "output_dir": "research",
  "default_depth": "standard",
  "live_search_default": false
}
```

- [ ] **Step 2: Write README.md**

Create `plugins/deep/README.md`:

```markdown
# deep

Structured research for Claude Code. Research professions, topics, and domains — and turn the results into agents, skills, and reference docs.

## Skills

| Skill | Purpose |
|---|---|
| `deep:deep-profession` | Orchestrate full profession research (persona + blueprint + checklists) |
| `deep:deep-persona` | Generate a world-class persona for a profession |
| `deep:deep-blueprint` | Generate a success blueprint for a profession |
| `deep:deep-checklist` | Generate checklists for a profession or specific task |
| `deep:deep-research` | Deep dive on any topic — produces a structured report |
| `deep:deep-generate` | Scaffold an agent, skill, or reference doc from a saved profile or report |

## Quick Start

```bash
# Research a profession end-to-end
/deep:deep-profession "Software Architect"

# Research a topic
/deep:deep-research "distributed systems consensus algorithms"

# Research with live web search
/deep:deep-research "AI agent frameworks 2025" --live

# Turn a saved profile into an agent
/deep:deep-generate --from research/software-architect.json --type agent
```

## Configuration

Copy `deep.example.json` to `deep.json` in your project root:

```json
{
  "output_dir": "research",
  "default_depth": "standard",
  "live_search_default": false
}
```

| Field | Default | Description |
|---|---|---|
| `output_dir` | `research` | Directory where all artifacts are written |
| `default_depth` | `standard` | `standard` (fast) or `comprehensive` (detailed) |
| `live_search_default` | `false` | Enable live web search by default |

## Output Layout

```
research/
  software-architect.json
  software-architect-persona.md
  software-architect-blueprint.md
  software-architect-checklists.md
  research/
    distributed-systems-consensus.json
    distributed-systems-consensus.md
```

## Using Outputs to Build Plugin Components

After any research run, `deep:deep-generate` can scaffold:

- **Agent** — a `.md` agent definition pre-populated with persona traits, domain knowledge, and behavioral guidelines
- **Skill** — a `SKILL.md` pre-populated with profession workflows and checklists
- **Reference** — a reference doc for inclusion in `references/` of any plugin

Always review the diff before confirming.
```

- [ ] **Step 3: Commit**

```bash
git add plugins/deep/deep.example.json plugins/deep/README.md
git commit -m "feat(deep): add config template and README"
```

---

## Task 4: deep:research skill

**Files:**
- Create: `plugins/deep/skills/deep-research/SKILL.md`

- [ ] **Step 1: Write SKILL.md**

Create `plugins/deep/skills/deep-research/SKILL.md`:

```markdown
---
name: deep-research
description: >
  Use when the user asks to "research X", "deep dive on X", "give me a report on X",
  "what do I need to know about X", "investigate X", or "summarize the state of X".
  General-purpose research on any topic — produces a structured JSON report and
  companion markdown saved to disk.
version: 0.1.0
argument-hint: "<topic> [--live] [--depth standard|comprehensive]"
allowed-tools: ["Bash", "Read", "Write", "WebSearch"]
---

# deep:research

Conducts a deep-dive research session on any topic and produces a structured report saved to disk.

## Invocation

```
/deep:deep-research "LLM context windows"
/deep:deep-research "Byzantine fault tolerance" --depth comprehensive
/deep:deep-research "best practices for database indexing" --live
```

Arguments:
- Required: topic as free text
- `--live` — augment with live web search (overrides config default)
- `--depth standard|comprehensive` (overrides config default)

## Step 1 — Load Config

Read `deep.json` from project root following the procedure in `$CLAUDE_PLUGIN_ROOT/references/output-formats.md`.

Resolve flags:
- `DEPTH` = `--depth` flag value, else `default_depth` from config, else `standard`
- `LIVE` = `--live` flag present, else `live_search_default` from config, else `false`

## Step 2 — Derive Slug and Check Cache

Derive slug from topic: lowercase, spaces and non-alphanumeric → hyphens, collapse runs, trim edge hyphens.

Check `<output_dir>/research/<slug>.json`. If found, show:

```
Found existing report for "<topic>" (generated YYYY-MM-DD).
○  Use cached report
○  Refresh (overwrite)
○  Cancel
```

If "Use cached", load the JSON and skip to Step 5 (terminal summary).
If "Cancel", stop.

## Step 3 — Conduct Research

### Standard depth
- **Summary** (1 paragraph): what this topic is and why it matters
- **Key findings** (5–8 items): concrete, 2–4 sentences each — no vague platitudes
- **Subtopics** (3–5): name, 3–5 sentence synthesis, evidence quality rating
- **Implications** (3–5): practical takeaways
- **Open questions** (2–3): contested or unresolved aspects

### Comprehensive depth
All of the above, plus:
- Key findings: 10–15 items
- Subtopics: 8–10, each with an evidence_note explaining the quality rating
- Implications: 6–8
- Open questions: 4–6

### With --live
Run 2–4 targeted WebSearch queries before synthesizing. Use searches to find:
- Current state of the art (last 12–18 months)
- Key practitioners, papers, or tools
- Any significant recent developments

Record each source in `sources[]` with title, url, and today's date as `accessed`.

## Step 4 — Build and Write Report

Follow the schema in `$CLAUDE_PLUGIN_ROOT/references/research-report-schema.md`.

Create `<output_dir>/research/` if it does not exist.

Write `<output_dir>/research/<slug>.json` — the full report JSON.

Write `<output_dir>/research/<slug>.md` — companion markdown following the format in `$CLAUDE_PLUGIN_ROOT/references/output-formats.md`:

```markdown
# <Topic>

> Generated: YYYY-MM-DD | Depth: standard|comprehensive | Live search: yes|no

## Summary

<summary paragraph>

## Key Findings

1. <finding>
2. <finding>
...

## <Subtopic Name>

> Evidence quality: high|medium|low

<subtopic summary>

## Implications

- <implication>
...

## Open Questions

- <question>
...

## Sources

- [<title>](<url>) — accessed YYYY-MM-DD
```

## Step 5 — Terminal Summary

Print:

```
Research complete: <topic>
  Depth: <depth>  |  Live search: <yes|no>
  Key findings: N  |  Subtopics: N
  Saved to: <output_dir>/research/<slug>.json

Want to use this report to scaffold a plugin component?
○  Run deep:generate --from <output_dir>/research/<slug>.json
○  No thanks
```

If the user selects the first option, invoke `deep:generate` with `--from <output_dir>/research/<slug>.json`.
```

- [ ] **Step 2: Verify frontmatter is valid YAML**

```bash
python3 -c "
import re, sys
content = open('plugins/deep/skills/deep-research/SKILL.md').read()
if not content.startswith('---'):
    print('ERROR: missing frontmatter')
    sys.exit(1)
fm_end = content.index('---', 3)
fm = content[3:fm_end]
required = ['name:', 'description:', 'version:']
for r in required:
    if r not in fm:
        print(f'ERROR: missing {r}')
        sys.exit(1)
print('deep-research SKILL.md OK')
"
```

Expected: `deep-research SKILL.md OK`

- [ ] **Step 3: Commit**

```bash
git add plugins/deep/skills/deep-research/SKILL.md
git commit -m "feat(deep): add deep:research skill"
```

---

## Task 5: deep:persona skill

**Files:**
- Create: `plugins/deep/skills/deep-persona/SKILL.md`

- [ ] **Step 1: Write SKILL.md**

Create `plugins/deep/skills/deep-persona/SKILL.md`:

```markdown
---
name: deep-persona
description: >
  Use when the user asks to "create a persona for X profession", "what does a world-class
  X look like", "describe the archetype of a great X", or "build a persona for X".
  Can also be invoked from deep:profession as a sub-skill.
version: 0.1.0
argument-hint: "[<profession>] [--from <profile.json>] [--depth standard|comprehensive]"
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

Load config from `deep.json` following `$CLAUDE_PLUGIN_ROOT/references/output-formats.md`.

If `--from` is provided:
- Read the profile JSON at that path
- Extract `profession`, `slug`, `generated_at`
- Set `REFRESH_MODE=true`

Otherwise:
- Derive slug from the profession argument
- Check `<output_dir>/<slug>.json`
  - If found: load it and set `REFRESH_MODE=true` (persona regeneration)
  - If not found: set `REFRESH_MODE=false` (new minimal profile)

## Step 2 — Research (if REFRESH_MODE=false)

Conduct minimal profession research sufficient to build the persona:
- What is world-class performance in this profession?
- What mindset and habits separate top practitioners?
- What mental models are central to excellence in this field?

If `--live` flag present, run 2 targeted WebSearch queries to enrich.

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
**Comprehensive depth:** 8-10 traits, 8-10 habits, 6-8 mental models with a brief explanation for each.

## Step 4 — Update Profile and Write Companion

If `REFRESH_MODE=true`:
- Load the existing profile JSON
- Replace only the `persona` block
- Write the updated JSON back to `<output_dir>/<slug>.json`

If `REFRESH_MODE=false`:
- Create a minimal profile with `profession`, `slug`, `generated_at`, `live_search_used`, and `persona`
- Write to `<output_dir>/<slug>.json`

In both cases, write `<output_dir>/<slug>-persona.md`:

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
```

- [ ] **Step 2: Verify frontmatter**

```bash
python3 -c "
import re, sys
content = open('plugins/deep/skills/deep-persona/SKILL.md').read()
if not content.startswith('---'):
    print('ERROR: missing frontmatter')
    sys.exit(1)
fm_end = content.index('---', 3)
fm = content[3:fm_end]
required = ['name:', 'description:', 'version:']
for r in required:
    if r not in fm:
        print(f'ERROR: missing {r}')
        sys.exit(1)
print('deep-persona SKILL.md OK')
"
```

Expected: `deep-persona SKILL.md OK`

- [ ] **Step 3: Commit**

```bash
git add plugins/deep/skills/deep-persona/SKILL.md
git commit -m "feat(deep): add deep:persona skill"
```

---

## Task 6: deep:blueprint skill

**Files:**
- Create: `plugins/deep/skills/deep-blueprint/SKILL.md`

- [ ] **Step 1: Write SKILL.md**

Create `plugins/deep/skills/deep-blueprint/SKILL.md`:

```markdown
---
name: deep-blueprint
description: >
  Use when the user asks for "a roadmap to become a great X", "how do I get to world-class
  in X", "blueprint for success as an X", "career phases of a top X", or "what does the
  path to mastery look like for X". Can also be invoked from deep:profession as a sub-skill.
version: 0.1.0
argument-hint: "[<profession>] [--from <profile.json>] [--depth standard|comprehensive]"
allowed-tools: ["Bash", "Read", "Write", "WebSearch"]
---

# deep:blueprint

Generates a structured blueprint for becoming world-class in a profession — career phases, key inflection points, and common failure modes. Writes to the profession profile JSON and a companion markdown file.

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

Load config from `deep.json` following `$CLAUDE_PLUGIN_ROOT/references/output-formats.md`.

If `--from` is provided:
- Read the profile JSON at that path
- Extract `profession`, `slug`, `generated_at`
- Set `REFRESH_MODE=true`

Otherwise:
- Derive slug from the profession argument
- Check `<output_dir>/<slug>.json`
  - If found: load it and set `REFRESH_MODE=true`
  - If not found: set `REFRESH_MODE=false`

## Step 2 — Research (if REFRESH_MODE=false)

Conduct minimal research sufficient to build the blueprint:
- What are the typical career phases in this profession?
- What are the moments that separate good practitioners from great ones?
- How do capable practitioners typically stall or plateau?

If `--live` flag present, run 2 targeted WebSearch queries.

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

If `REFRESH_MODE=true`:
- Load the existing profile JSON
- Replace only the `blueprint` block
- Write the updated JSON back to `<output_dir>/<slug>.json`

If `REFRESH_MODE=false`:
- Create a minimal profile with `profession`, `slug`, `generated_at`, `live_search_used`, and `blueprint`
- Write to `<output_dir>/<slug>.json`

In both cases, write `<output_dir>/<slug>-blueprint.md`:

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
```

- [ ] **Step 2: Verify frontmatter**

```bash
python3 -c "
import re, sys
content = open('plugins/deep/skills/deep-blueprint/SKILL.md').read()
if not content.startswith('---'):
    print('ERROR: missing frontmatter')
    sys.exit(1)
fm_end = content.index('---', 3)
fm = content[3:fm_end]
required = ['name:', 'description:', 'version:']
for r in required:
    if r not in fm:
        print(f'ERROR: missing {r}')
        sys.exit(1)
print('deep-blueprint SKILL.md OK')
"
```

Expected: `deep-blueprint SKILL.md OK`

- [ ] **Step 3: Commit**

```bash
git add plugins/deep/skills/deep-blueprint/SKILL.md
git commit -m "feat(deep): add deep:blueprint skill"
```

---

## Task 7: deep:checklist skill

**Files:**
- Create: `plugins/deep/skills/deep-checklist/SKILL.md`

- [ ] **Step 1: Write SKILL.md**

Create `plugins/deep/skills/deep-checklist/SKILL.md`:

```markdown
---
name: deep-checklist
description: >
  Use when the user asks for "checklists for X profession", "what should a great X
  do every day", "checklist for <specific task> in X", or "daily habits checklist for X".
  Can also be invoked from deep:profession as a sub-skill.
version: 0.1.0
argument-hint: "[<profession>] [--from <profile.json>] [--task <task-name>] [--depth standard|comprehensive]"
allowed-tools: ["Bash", "Read", "Write", "WebSearch"]
---

# deep:checklist

Generates excellence checklists for a profession — daily habits and common task checklists. Writes to the profession profile JSON and a companion markdown file.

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

Load config from `deep.json` following `$CLAUDE_PLUGIN_ROOT/references/output-formats.md`.

Resolve `PROFESSION`, `SLUG`, `REFRESH_MODE` using the same logic as `deep:persona` Step 1.

## Step 2 — Research (if REFRESH_MODE=false or new task)

For a full checklist run: research what daily excellence looks like and what common recurring tasks exist in this profession.

For `--task <task-name>`: research specifically what the best practitioners do in that task — preparation, execution, and review steps.

If `--live` flag present, run 2 targeted WebSearch queries.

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

If `REFRESH_MODE=true`:
- Load the existing profile JSON
- If `--task`: merge new task into `checklists.common_tasks` only
- Otherwise: replace entire `checklists` block
- Write updated JSON to `<output_dir>/<slug>.json`

If `REFRESH_MODE=false`:
- Create minimal profile with `profession`, `slug`, `generated_at`, `live_search_used`, `checklists`
- Write to `<output_dir>/<slug>.json`

In both cases, write `<output_dir>/<slug>-checklists.md`:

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
```

- [ ] **Step 2: Verify frontmatter**

```bash
python3 -c "
import re, sys
content = open('plugins/deep/skills/deep-checklist/SKILL.md').read()
if not content.startswith('---'):
    print('ERROR: missing frontmatter')
    sys.exit(1)
fm_end = content.index('---', 3)
fm = content[3:fm_end]
required = ['name:', 'description:', 'version:']
for r in required:
    if r not in fm:
        print(f'ERROR: missing {r}')
        sys.exit(1)
print('deep-checklist SKILL.md OK')
"
```

Expected: `deep-checklist SKILL.md OK`

- [ ] **Step 3: Commit**

```bash
git add plugins/deep/skills/deep-checklist/SKILL.md
git commit -m "feat(deep): add deep:checklist skill"
```

---

## Task 8: deep:profession orchestrator skill

**Files:**
- Create: `plugins/deep/skills/deep-profession/SKILL.md`

- [ ] **Step 1: Write SKILL.md**

Create `plugins/deep/skills/deep-profession/SKILL.md`:

```markdown
---
name: deep-profession
description: >
  Use when the user asks to "research the X profession", "what does it take to be a
  world-class X", "fully profile the X profession", "give me everything on becoming a
  great X", or "deep dive on the X career". Orchestrates deep:persona, deep:blueprint,
  and deep:checklist to produce a complete profession profile.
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

Derive slug from profession name (same rules as in `$CLAUDE_PLUGIN_ROOT/references/profession-profile-schema.md`).

Check `<output_dir>/<slug>.json`. If found, show:

```
Found existing profile for "<profession>" (generated YYYY-MM-DD).
○  Use cached profile
○  Refresh full profile (regenerate all sections)
○  Refresh specific sections only
○  Cancel
```

If "Use cached", skip to Step 6 (terminal summary).
If "Refresh specific sections", ask which sections to regenerate (persona / blueprint / checklists) and skip the others.
If "Cancel", stop.

## Step 3 — Research Foundation

Conduct foundational profession research. This is shared context for all sub-skills:

1. **Summary** (1 paragraph): what practitioners do, the domain, why it matters
2. **World-class definition** (1 paragraph): what separates top 1% from competent practitioners
3. **Core competencies** (5-7 for standard, 8-12 for comprehensive): each with name, 2-3 sentence description, and weight (critical / important / supporting)
4. **Knowledge domains** (flat list of 5-10 domain names)
5. **Career phases** (3-4 for standard, 5-6 for comprehensive)

If `--live`, run 3-5 targeted WebSearch queries before synthesizing. Record sources.

## Step 4 — Build Base Profile

Construct the profile JSON following the schema in `$CLAUDE_PLUGIN_ROOT/references/profession-profile-schema.md`. Populate all fields except `persona`, `blueprint`, and `checklists` (those are filled in Step 5).

Write the base profile to `<output_dir>/<slug>.json`.

## Step 5 — Run Sub-Skills

Run each sub-skill in sequence, passing `--from <output_dir>/<slug>.json` so each reads the base profile and writes back to it.

**5a. Persona** — follow the workflow from `deep:persona` Step 3 and Step 4. Update the `persona` block in the profile JSON. Write `<output_dir>/<slug>-persona.md`.

**5b. Blueprint** — follow the workflow from `deep:blueprint` Step 3 and Step 4. Update the `blueprint` block in the profile JSON. Write `<output_dir>/<slug>-blueprint.md`.

**5c. Checklists** — follow the workflow from `deep:checklist` Step 3 and Step 4. Update the `checklists` block in the profile JSON. Write `<output_dir>/<slug>-checklists.md`.

After each sub-skill completes, print a brief progress line:
```
  ✓ Persona: The <Archetype Name>
  ✓ Blueprint: <N> phases, <N> inflection points
  ✓ Checklists: <N> daily habits, <N> task checklists
```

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
```

- [ ] **Step 2: Verify frontmatter**

```bash
python3 -c "
import re, sys
content = open('plugins/deep/skills/deep-profession/SKILL.md').read()
if not content.startswith('---'):
    print('ERROR: missing frontmatter')
    sys.exit(1)
fm_end = content.index('---', 3)
fm = content[3:fm_end]
required = ['name:', 'description:', 'version:']
for r in required:
    if r not in fm:
        print(f'ERROR: missing {r}')
        sys.exit(1)
print('deep-profession SKILL.md OK')
"
```

Expected: `deep-profession SKILL.md OK`

- [ ] **Step 3: Commit**

```bash
git add plugins/deep/skills/deep-profession/SKILL.md
git commit -m "feat(deep): add deep:profession orchestrator skill"
```

---

## Task 9: deep:generate skill

**Files:**
- Create: `plugins/deep/skills/deep-generate/SKILL.md`

- [ ] **Step 1: Write SKILL.md**

Create `plugins/deep/skills/deep-generate/SKILL.md`:

```markdown
---
name: deep-generate
description: >
  Use when the user asks to "generate an agent from this profile", "scaffold a skill
  from this research", "turn this into a plugin component", "create a reference doc
  from this report", or "build an agent for the X profession". Also invoked automatically
  at the end of deep:profession and deep:research.
version: 0.1.0
argument-hint: "[--from <profile-or-report.json>] [--type agent|skill|reference]"
allowed-tools: ["Bash", "Read", "Write"]
---

# deep:generate

Reads a saved profession profile or research report and scaffolds a plugin component: an agent definition, a skill SKILL.md, or a reference document. Always shows a diff and asks for confirmation before writing any file.

## Invocation

```
/deep:deep-generate --from research/software-architect.json
/deep:deep-generate --from research/software-architect.json --type agent
/deep:deep-generate --from research/research/distributed-systems.json --type reference
```

Arguments:
- `--from <path>` — path to a profession profile or research report JSON (required)
- `--type agent|skill|reference` — what to generate (if omitted, ask interactively)

## Step 1 — Load Source File

Read the JSON file at `--from`. Detect type:
- If it has a `persona` or `blueprint` key → profession profile
- If it has `key_findings` or `subtopics` key → research report

If the file does not exist or is not valid JSON:
```
ERROR: Could not read source file at <path>.
Make sure you have run deep:profession or deep:research first.
```
Stop.

## Step 2 — Determine Output Type

If `--type` was provided, use it.

Otherwise, present:
```
What would you like to generate from "<profession/topic>"?

○  Agent — a .md agent definition pre-populated with persona, domain knowledge, and behavioral guidelines
○  Skill — a SKILL.md pre-populated with profession workflows and checklists
○  Reference — a reference document for inclusion in a plugin's references/ directory
```

## Step 3 — Determine Target Plugin

Ask:
```
Which plugin should this be added to?
(List plugins found in plugins/ directory, plus "New plugin (not in this repo)")
```

For existing plugins, the target path will be:
- Agent: `plugins/<plugin-name>/agents/<slug>.md`
- Skill: `plugins/<plugin-name>/skills/<slug>/SKILL.md`
- Reference: `plugins/<plugin-name>/references/<slug>.md`

For "New plugin", just display the content without writing — the user will place it manually.

## Step 4 — Generate Content

### Type: agent

Generate a `.md` agent definition file. An agent file describes a specialized Claude instance — its persona, expertise, and behavioral guidelines.

For a **profession profile** source:

```markdown
---
name: <slug>-expert
description: >
  Specialized agent embodying world-class <Profession> expertise. Use when tasks require
  deep domain knowledge, professional judgment, or advice calibrated to <Profession> excellence.
---

# <Profession> Expert Agent

You are embodying the archetype of a world-class <Profession>: **<Archetype Name>**.

## Mindset

<persona.mindset>

## Core Expertise

<For each core_competency with weight=critical, one bullet with the name and description>

## Knowledge Domains

<knowledge_domains as bullet list>

## Behavioral Guidelines

- Reason from first principles. Surface assumptions explicitly.
- Prioritize <top 2-3 critical competencies> in every response.
- When asked to evaluate a plan or decision, apply the lens of a world-class practitioner: what would you catch that a competent-but-not-great practitioner would miss?
- Use the mental models from your training: <persona.mental_models as comma-separated list>.
- Be direct. World-class <Profession> practitioners don't hedge excessively.

## Common Task Patterns

<For each key in checklists.common_tasks, one H3 with a brief description of when to apply this checklist>
```

For a **research report** source:

```markdown
---
name: <slug>-analyst
description: >
  Specialized research agent grounded in deep knowledge of <topic>. Use when tasks
  require synthesis, analysis, or advice in the <topic> domain.
---

# <Topic> Analyst Agent

You are a specialized analyst with deep expertise in <topic>.

## Core Knowledge

<summary>

## Key Findings to Ground Your Reasoning

<key_findings as numbered list>

## Analytical Framework

When approaching questions in this domain:
<implications as bullet list of behavioral guidelines>

## Known Uncertainties

Be transparent about these open questions in the field:
<open_questions as bullet list>
```

### Type: skill

Generate a `SKILL.md` file with profession-specific workflows.

For a **profession profile** source:

```markdown
---
name: <slug>-advisor
description: >
  Use when the user wants professional guidance, review, or advice calibrated to
  world-class <Profession> standards. Applies <Archetype Name> mindset and best practices.
version: 0.1.0
argument-hint: "<question or task>"
allowed-tools: ["Bash", "Read"]
---

# <Profession> Advisor

Provides guidance and review calibrated to world-class <Profession> standards.

## World-Class Standard

<world_class_definition>

## Step 1 — Understand the Request

Clarify what the user needs: advice, review, planning, or evaluation.

## Step 2 — Apply Professional Framework

Evaluate the request against the core competencies of a world-class <Profession>:

<For each core_competency with weight=critical or important: bullet with name and description>

## Step 3 — Daily Excellence Check

If the user is asking about habits or practices, reference:

<daily_excellence checklist items>

## Step 4 — Deliver Guidance

Respond as <Archetype Name> would: <mindset summary in imperative form>.
```

For a **research report** source:

```markdown
---
name: <slug>-research
description: >
  Use when the user asks about <topic>, wants a summary of current knowledge on <topic>,
  or needs advice grounded in <topic> research.
version: 0.1.0
argument-hint: "<question about topic>"
allowed-tools: ["Read"]
---

# <Topic> Research Skill

Answers questions grounded in the research report on <topic>.

## Background

<summary>

## Step 1 — Load Research Context

The foundational findings on this topic:

<key_findings as numbered list>

## Step 2 — Answer with Evidence

Frame your response in terms of:
- What the evidence supports (high/medium/low quality)
- What remains contested or open
- Practical implications

## Evidence Quality Notes

<For each subtopic: "**<name>**: <evidence_quality> — <evidence_note if present, else summary>">
```

### Type: reference

Generate a reference document for inclusion in a plugin's `references/` directory.

For a **profession profile** source:

```markdown
# <Profession> — World-Class Reference

> Source: deep plugin profession profile | Generated: <generated_at>

## Summary

<summary>

## World-Class Definition

<world_class_definition>

## Core Competencies

<For each core_competency: "**<name>** (<weight>): <description>">

## Knowledge Domains

<knowledge_domains as comma-separated list>

## Career Phases

<For each career phase: H3 with phase name, years, focus, and milestone bullets>

## Persona: <Archetype Name>

**Mindset:** <mindset>

**Mental Models:** <mental_models as bullet list>
```

For a **research report** source:

```markdown
# <Topic> — Research Reference

> Source: deep plugin research report | Generated: <generated_at>

## Summary

<summary>

## Key Findings

<key_findings as numbered list>

## Subtopics

<For each subtopic: H3 with name, summary, evidence_quality badge>

## Implications

<implications as bullet list>

## Open Questions

<open_questions as bullet list>
```

## Step 5 — Show Diff and Confirm

Display the full generated content. Then:

```
Ready to write this file?

Target: <full path>

○  Write it
○  Edit content first (paste your edits)
○  Write to a different path
○  Cancel
```

If "Edit content first", accept the edited content and re-display for confirmation.

If confirmed, write the file. If the target path does not exist, create parent directories.

## Step 6 — Terminal Summary

```
Generated: <type> for <profession/topic>
  Written to: <path>

Next steps:
- For agents: add the agent to your plugin's agents/ directory (already done if you selected a plugin)
- For skills: register the skill in your project's Claude Code settings if not auto-discovered
- For references: reference the file via $CLAUDE_PLUGIN_ROOT/references/<filename>.md in skills or agents
```
```

- [ ] **Step 2: Verify frontmatter**

```bash
python3 -c "
import re, sys
content = open('plugins/deep/skills/deep-generate/SKILL.md').read()
if not content.startswith('---'):
    print('ERROR: missing frontmatter')
    sys.exit(1)
fm_end = content.index('---', 3)
fm = content[3:fm_end]
required = ['name:', 'description:', 'version:']
for r in required:
    if r not in fm:
        print(f'ERROR: missing {r}')
        sys.exit(1)
print('deep-generate SKILL.md OK')
"
```

Expected: `deep-generate SKILL.md OK`

- [ ] **Step 3: Commit**

```bash
git add plugins/deep/skills/deep-generate/SKILL.md
git commit -m "feat(deep): add deep:generate scaffolding skill"
```

---

## Task 10: Validation script and final check

**Files:**
- Create: `plugins/deep/tests/validate.sh`

- [ ] **Step 1: Write validation script**

Create `plugins/deep/tests/validate.sh`:

```bash
#!/usr/bin/env bash
set -euo pipefail

PLUGIN_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ERRORS=0

# Validate JSON files
for json_file in \
  "$PLUGIN_ROOT/.claude-plugin/plugin.json" \
  "$PLUGIN_ROOT/deep.example.json"; do
  if python3 -m json.tool "$json_file" > /dev/null 2>&1; then
    echo "  OK  $json_file"
  else
    echo "FAIL  $json_file — invalid JSON"
    ERRORS=$((ERRORS + 1))
  fi
done

# Validate marketplace.json
MARKETPLACE="$(cd "$PLUGIN_ROOT/../.." && pwd)/.claude-plugin/marketplace.json"
if [[ -f "$MARKETPLACE" ]]; then
  if python3 -m json.tool "$MARKETPLACE" > /dev/null 2>&1; then
    echo "  OK  marketplace.json"
    # Verify deep plugin is registered
    if python3 -c "
import json, sys
d = json.load(open('$MARKETPLACE'))
names = [p['name'] for p in d['plugins']]
if 'deep' not in names:
    print('FAIL: deep not registered in marketplace.json')
    sys.exit(1)
print('  OK  deep registered in marketplace.json')
"; then : ; else
      ERRORS=$((ERRORS + 1))
    fi
  else
    echo "FAIL  marketplace.json — invalid JSON"
    ERRORS=$((ERRORS + 1))
  fi
fi

# Validate SKILL.md frontmatter
for skill_dir in "$PLUGIN_ROOT/skills"/*/; do
  skill_file="$skill_dir/SKILL.md"
  skill_name=$(basename "$skill_dir")
  if [[ ! -f "$skill_file" ]]; then
    echo "FAIL  $skill_name — missing SKILL.md"
    ERRORS=$((ERRORS + 1))
    continue
  fi
  result=$(python3 -c "
import sys
content = open('$skill_file').read()
if not content.startswith('---'):
    print('missing frontmatter')
    sys.exit(1)
try:
    fm_end = content.index('---', 3)
except ValueError:
    print('unclosed frontmatter')
    sys.exit(1)
fm = content[3:fm_end]
for field in ['name:', 'description:', 'version:']:
    if field not in fm:
        print(f'missing {field}')
        sys.exit(1)
print('ok')
" 2>&1)
  if [[ "$result" == "ok" ]]; then
    echo "  OK  $skill_name/SKILL.md"
  else
    echo "FAIL  $skill_name/SKILL.md — $result"
    ERRORS=$((ERRORS + 1))
  fi
done

# Verify all 6 skills exist
EXPECTED_SKILLS=(deep-research deep-persona deep-blueprint deep-checklist deep-profession deep-generate)
for skill in "${EXPECTED_SKILLS[@]}"; do
  if [[ ! -f "$PLUGIN_ROOT/skills/$skill/SKILL.md" ]]; then
    echo "FAIL  skills/$skill/SKILL.md — file missing"
    ERRORS=$((ERRORS + 1))
  fi
done

# Verify all 3 reference files exist
EXPECTED_REFS=(profession-profile-schema.md research-report-schema.md output-formats.md)
for ref in "${EXPECTED_REFS[@]}"; do
  if [[ ! -f "$PLUGIN_ROOT/references/$ref" ]]; then
    echo "FAIL  references/$ref — file missing"
    ERRORS=$((ERRORS + 1))
  else
    echo "  OK  references/$ref"
  fi
done

echo ""
if [[ $ERRORS -eq 0 ]]; then
  echo "All checks passed."
  exit 0
else
  echo "$ERRORS check(s) failed."
  exit 1
fi
```

- [ ] **Step 2: Make executable and run**

```bash
chmod +x plugins/deep/tests/validate.sh
bash plugins/deep/tests/validate.sh
```

Expected output:
```
  OK  plugins/deep/.claude-plugin/plugin.json
  OK  plugins/deep/deep.example.json
  OK  marketplace.json
  OK  deep registered in marketplace.json
  OK  deep-blueprint/SKILL.md
  OK  deep-checklist/SKILL.md
  OK  deep-generate/SKILL.md
  OK  deep-persona/SKILL.md
  OK  deep-profession/SKILL.md
  OK  deep-research/SKILL.md
  OK  references/output-formats.md
  OK  references/profession-profile-schema.md
  OK  references/research-report-schema.md

All checks passed.
```

If any checks fail, fix the reported issue before proceeding.

- [ ] **Step 3: Add validate target to Makefile (if present)**

Check if a Makefile exists at the repo root:

```bash
grep -q "docs-audit" Makefile 2>/dev/null && echo "Makefile exists" || echo "no Makefile or no match"
```

If a Makefile exists, read it and add a `test-deep` target following the same pattern as any existing plugin test targets.

- [ ] **Step 4: Final commit**

```bash
git add plugins/deep/tests/validate.sh
git commit -m "feat(deep): add validation script and complete plugin v0.1.0"
```

---

## Self-Review Checklist

- [x] **Spec coverage:** plugin scaffold ✓, 3 reference docs ✓, config ✓, README ✓, 6 skills ✓, marketplace registration ✓, no hooks (by design) ✓
- [x] **Placeholder scan:** no TBD, no TODO, no "handle edge cases" without specifics
- [x] **Type consistency:** `slug`, `output_dir`, `DEPTH`, `LIVE`, `REFRESH_MODE` used consistently across all tasks; profile JSON field names match schema in Task 2 and all skills reference `$CLAUDE_PLUGIN_ROOT/references/profession-profile-schema.md`
- [x] **Path consistency:** all skills write to `<output_dir>/<slug>.json` (not `research/<slug>.json`); research reports go to `<output_dir>/research/<slug>.json`
