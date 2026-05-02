# deep Plugin — Design Spec

**Date:** 2026-05-01  
**Status:** Approved  
**Author:** logikone

---

## Overview

`deep` is a Claude Code plugin for structured research. Its primary use case is profession research — determining what it takes to be a world-class leader in a given field — but it also supports general-purpose topic deep dives. All generated artifacts are saved as structured JSON + companion markdown files, and can be fed into `deep:generate` to scaffold new agents, skills, or reference documents.

---

## Plugin Structure

```
plugins/deep/
  .claude-plugin/plugin.json
  skills/
    deep-profession/SKILL.md    # orchestrator — runs all sub-skills for a profession
    deep-persona/SKILL.md       # world-class persona for a profession
    deep-blueprint/SKILL.md     # blueprint for success (phases, milestones, habits)
    deep-checklist/SKILL.md     # checklists for success or common profession tasks
    deep-research/SKILL.md      # general-purpose deep dive on any topic
    deep-generate/SKILL.md      # scaffold an agent or skill from a saved profile
  references/
    profession-profile-schema.md   # canonical data model (the shared currency)
    research-report-schema.md      # data model for general research reports
    output-formats.md              # how artifacts are written to disk
  deep.example.json               # config: output_dir, default_depth
  README.md
```

---

## Architecture

The plugin is built around a single central artifact: the **profession profile** — a structured JSON file written to `<output_dir>/<profession-slug>.json`. All sub-skills read from and contribute to this file. Research reports follow a parallel schema at `<output_dir>/research/<topic-slug>.json`.

No hooks are needed for v0.1.0. The plugin is entirely skill-driven.

---

## Data Model

### Profession Profile (`<slug>.json`)

```json
{
  "profession": "Cardiothoracic Surgeon",
  "slug": "cardiothoracic-surgeon",
  "generated_at": "2026-05-01",
  "live_search_used": false,
  "summary": "One-paragraph synthesis of what this profession is.",
  "world_class_definition": "What separates top 1% from competent practitioners.",
  "core_competencies": [
    { "name": "Technical Precision", "description": "...", "weight": "critical" }
  ],
  "knowledge_domains": ["anatomy", "pharmacology"],
  "career_phases": [
    { "phase": "Residency", "years": "1-5", "focus": "...", "milestones": ["..."] }
  ],
  "persona": {
    "name": "The Archetype Name",
    "traits": ["..."],
    "mindset": "...",
    "daily_habits": ["..."],
    "mental_models": ["..."]
  },
  "blueprint": {
    "phases": [],
    "key_inflection_points": ["..."],
    "common_failure_modes": ["..."]
  },
  "checklists": {
    "daily_excellence": ["..."],
    "common_tasks": {
      "pre-op": ["..."],
      "post-op": ["..."]
    }
  },
  "sources": []
}
```

### Research Report (`research/<slug>.json`)

```json
{
  "topic": "LLM Context Windows",
  "slug": "llm-context-windows",
  "generated_at": "2026-05-01",
  "live_search_used": true,
  "summary": "...",
  "key_findings": ["..."],
  "subtopics": [
    { "name": "...", "summary": "...", "evidence_quality": "high|medium|low" }
  ],
  "implications": ["..."],
  "sources": []
}
```

---

## Skills

### `deep:profession <name> [--live] [--depth standard|comprehensive]`

The orchestrator. Checks if a profile already exists for the profession — if so, offers to refresh or use cached. Runs research, builds the full profile JSON, then calls `deep:persona`, `deep:blueprint`, and `deep:checklist` in sequence. Writes companion markdown files alongside the JSON. Ends with a terminal summary and an offer to run `deep:generate`.

### `deep:persona [--from <profile.json>] [<profession>]`

Generates or regenerates the persona section of a profession profile. If `--from` is given, reads the existing profile and updates only the persona block. Without it, runs minimal research first. Writes a `<slug>-persona.md` companion file.

### `deep:blueprint [--from <profile.json>] [<profession>]`

Generates the career phases, inflection points, and failure modes section. Writes `<slug>-blueprint.md`. Follows the same `--from` pattern as `deep:persona`.

### `deep:checklist [--from <profile.json>] [<profession>] [--task <task-name>]`

Generates the checklist bundle or a single named task checklist with `--task`. Writes `<slug>-checklists.md`. Follows the same `--from` pattern as other sub-skills.

### `deep:research <topic> [--live] [--depth standard|comprehensive]`

General-purpose deep dive on any topic (not profession-specific). Produces a research report JSON + companion markdown. Uses Claude's knowledge by default; adds live web search with `--live`. Ends with an offer to run `deep:generate` to turn the report into a reference document for a new skill.

### `deep:generate [--from <profile-or-report.json>] [--type agent|skill|reference]`

Reads a saved profession profile or research report. Presents options for what to generate: an agent definition (`.md`), a skill (`SKILL.md`), or a reference document. Scaffolds the file(s) in the correct plugin directory and shows a diff for review before writing.

---

## Configuration

**`deep.example.json`** (placed in consuming project root):

```json
{
  "output_dir": "research",
  "default_depth": "standard",
  "live_search_default": false
}
```

No local config file — all settings are project-level.

---

## Output Layout

```
research/
  cardiothoracic-surgeon.json
  cardiothoracic-surgeon-persona.md
  cardiothoracic-surgeon-blueprint.md
  cardiothoracic-surgeon-checklists.md
  research/
    llm-context-windows.json
    llm-context-windows.md
```

---

## Depth Modes

| Mode | Behavior |
|---|---|
| `standard` | Core competencies, 3–5 career phases, key checklists. Fast. |
| `comprehensive` | Extended competency breakdown, more checklist tasks, richer persona detail. |

---

## Live Search Behavior

- Default: off. Claude synthesizes from built-in knowledge.
- `--live` flag: WebSearch is called to enrich with current thought leaders, tools, trends, and benchmarks.
- `live_search_default: true` in config enables it by default for all skills.
- Sources are always recorded in the profile/report JSON when live search is used.

---

## Downstream Generation (`deep:generate`)

The `deep:generate` skill is the bridge between research artifacts and plugin components. Given a profession profile or research report, it can produce:

- **Agent** — a `.md` agent definition file pre-populated with world-class persona traits, domain knowledge, and behavioral guidelines derived from the profile
- **Skill** — a `SKILL.md` file pre-populated with profession-specific workflows and checklists
- **Reference** — a reference document summarizing key findings, suitable for inclusion in `references/` of any plugin

The user reviews a diff before any file is written.

---

## v0.1.0 Scope

- All 6 skills implemented
- `references/profession-profile-schema.md`, `research-report-schema.md`, `output-formats.md`
- `deep.example.json` config template
- `README.md`
- No hooks
- Registered in `marketplace.json`
