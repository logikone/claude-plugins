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
