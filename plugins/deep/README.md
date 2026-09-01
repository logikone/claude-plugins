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

Per-developer overrides go in `deep.local.json` (gitignored). It is merged over
`deep.json` key by key, so it only needs the keys you want to change. Both
files are read from the project root, so skills behave the same whether you
invoke them from the root or a subdirectory.

## Helper Scripts

Skills never read `deep.json` or hand-edit a profile JSON. Two scripts under
`scripts/` own that logic:

- **`deep-config.sh`** — merges `deep.json` with `deep.local.json` and resolves
  `output_dir`, `default_depth`, and `live_search_default`, applying the
  flag > config > default precedence and rejecting an invalid depth.
- **`deep-artifact.sh`** — derives slugs, resolves artifact paths, checks for a
  cached artifact, and performs every profile write. `put-block` replaces one
  section of a profile while preserving the rest, so `deep:persona` cannot
  clobber a blueprint written by `deep:blueprint`.

Both require `jq`. See `references/helper-scripts.md` for the full contract and
exit codes.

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
