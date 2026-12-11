# deep

Structured research for Claude Code. Research professions, topics, and domains — and turn the results into agents, skills, and reference docs.

## Installation

```
/plugin marketplace add logikone/claude-plugins
/plugin install deep@logikone
```

The helper scripts need `jq` and `bash` on `PATH`. Live web search needs a Claude Code session that
can search the web.

## Skills

| Skill | Purpose |
|---|---|
| `deep:deep-workflow` | Guided end-to-end run: classify, plan, research, generate |
| `deep:deep-profession` | Orchestrate full profession research (persona + blueprint + checklists) |
| `deep:deep-persona` | Generate a world-class persona for a profession |
| `deep:deep-blueprint` | Generate a success blueprint for a profession |
| `deep:deep-checklist` | Generate checklists for a profession or specific task |
| `deep:deep-research` | Deep dive on any topic — produces a structured report |
| `deep:deep-generate` | Scaffold an agent, skill, or reference doc from a saved profile or report |

## Quick Start

```bash
# Guided end-to-end: research a subject and build a component from it
/deep:deep-workflow "Software Architect"

# Resume a run you stopped
/deep:deep-workflow --resume software-architect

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
| `output_dir` | `research` | Directory where all research artifacts are written |
| `default_depth` | `standard` | `standard` (fast) or `comprehensive` (detailed) |
| `live_search_default` | `false` | Enable live web search by default |

Per-developer overrides go in `deep.local.json` (gitignored), merged over
`deep.json` key by key — it only needs the keys you want to change. Both files
resolve from the project root, so a skill behaves the same invoked from the
root or a subdirectory.

## Helper Scripts

Skills never read `deep.json` or hand-edit a profile JSON. Three scripts under
`scripts/` own that logic:

- **`deep-config.sh`** — merges `deep.json` with `deep.local.json` and resolves
  `output_dir`, `default_depth`, and `live_search_default`, applying the
  flag > config > default precedence and rejecting an invalid depth.
- **`deep-artifact.sh`** — derives slugs, resolves artifact paths, checks for a
  cached artifact, and performs every profile write. `put-block` replaces one
  section of a profile while preserving the rest, so `deep:persona` cannot
  clobber a blueprint written by `deep:blueprint`. `component-path` resolves
  where a generated component lands instead.
- **`deep-workflow.sh`** — owns run state for `deep:deep-workflow`: one manifest
  per run recording the plan, the goal, and each research artifact's status.
  `init` exits 3 rather than overwrite a run in progress, and archives a
  completed one.
  Manifest paths are stored repo-relative and handed back absolute by `done`
  and `paths`, so the file stays committable and its consumers stay portable.

All three require `jq`. See `references/helper-scripts.md` for the full contract and
exit codes.

## Output Layout

```
research/
  .deep-workflow/
    software-architect.json
    software-architect.20260814T090000Z.json   # archived earlier run
  software-architect.json
  software-architect-persona.md
  software-architect-blueprint.md
  software-architect-checklists.md
  research/
    distributed-systems-consensus.json
    distributed-systems-consensus.md
```

`.deep-workflow/` holds run state, not research. Add it to `.gitignore` if
you would rather not commit it — the research artifacts are unaffected
either way.

## Using Outputs to Build Plugin Components

After any research run, `deep:deep-generate` can scaffold:

- **Agent** — a `.md` agent definition pre-populated with persona traits, domain knowledge, and behavioral guidelines
- **Skill** — a `SKILL.md` pre-populated with profession workflows and checklists
- **Reference** — a reference doc for inclusion in `references/` of any plugin

Always review the diff before confirming.

## Tests

```
make test-deep
bash plugins/deep/scripts/tests/deep-config-test.sh
bash plugins/deep/scripts/tests/deep-artifact-test.sh
bash plugins/deep/scripts/tests/deep-workflow-test.sh
```

`make test-deep` runs `tests/validate.sh`, which checks the manifests, the example config, and the skill
files. The three script tests cover the helper scripts. CI runs both groups.
