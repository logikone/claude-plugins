---
name: deep-research
description: >
  Use when the user asks to "research X", "deep dive on X", "give me a report on X",
  "what do I need to know about X", "investigate X", or "summarize the state of X".
  General-purpose research on any topic. Saves a structured JSON report and
  companion markdown to disk.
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
`WebSearch` is a deferred tool — load its schema via `ToolSearch` (`ToolSearch({query: "select:WebSearch"})`) before the first call.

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
