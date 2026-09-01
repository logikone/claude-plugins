# Profession Profile Schema

The profession profile is the central artifact of the `deep` plugin. All sub-skills read from and contribute to this file. It is written to `<output_dir>/<slug>.json`.

## Full Schema

```json
{
  "profession": "string — canonical name of the profession (e.g., 'Cardiothoracic Surgeon')",
  "slug": "string — URL-safe identifier. See Slug Derivation below; derive it with deep-artifact.sh, never by hand.",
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

| Field | standard | comprehensive |
|---|---|---|
| `core_competencies` | 5-7 | 8-12 |
| `knowledge_domains` | 5-10 | 10-15 |
| `career_phases` | 3-4 | 5-6 |
| `persona.traits` | 5-7 | 8-10 |
| `persona.daily_habits` | 5-7 | 8-12 |
| `persona.mental_models` | 4-6 | 6-8 |
| `blueprint.phases` | 3-4 | 5-6 |
| `blueprint.key_inflection_points` | 4-6 | 6-8 |
| `blueprint.common_failure_modes` | 4-6 | 6-8 |
| `checklists.daily_excellence` | 5-8 items | 8-12 items |
| `checklists.common_tasks` | 2-3 task types, 5-8 items each | 4-6 task types, 8-12 items each |

## Slug Derivation

```bash
slug=$(bash "${CLAUDE_PLUGIN_ROOT}/scripts/deep-artifact.sh" slug "$profession")
```

Lowercase, non-alphanumeric runs collapsed to single hyphens, edge hyphens
trimmed. Example: "Cardiothoracic Surgeon" → `cardiothoracic-surgeon`.

Derive it here and nowhere else — a second implementation drifts, and a
profile whose slug does not match its filename is unfindable by every other
skill.
