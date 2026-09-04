---
name: deep-research
description: >
  Use when the user asks to "research X", "deep dive on X", "give me a report on X",
  "what do I need to know about X", "investigate X", or "summarize the state of X".
  General-purpose research on any topic. Saves a structured JSON report and
  companion markdown to disk.
version: 0.1.0
argument-hint: "<topic> [--live] [--depth standard|comprehensive] [--in-workflow] [--refresh]"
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
- `--in-workflow` — this run is a stage of `deep:deep-workflow`. Suppresses the
  cache prompt in Step 2 and the scaffold offer in Step 5, and prints the
  artifact path as the final line so the workflow can record it. Not meant to be
  passed by hand.
- `--refresh` — regenerate even when a cached report exists. Meaningful only
  with `--in-workflow`; without it, Step 2's prompt already offers a refresh.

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
SLUG=$(bash "$DA" slug "<topic>")
REPORT=$(bash "$DA" path report "$SLUG")
bash "$DA" check "$REPORT"
```

`check` exits 0 and prints `generated_at` on a hit, exits 1 on a miss, and
never writes.

**Under `--in-workflow`, do not prompt.**

- `--in-workflow`, no `--refresh`, cache hit → use the cached report, print
  `Using cached report for "<topic>" (generated YYYY-MM-DD).`, and skip to
  Step 5.
- `--in-workflow` with `--refresh` → proceed normally, regenerating the report.

Without `--in-workflow`, show the standalone prompt on a hit:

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

Write the report JSON — `write` creates `<output_dir>/research/` if it does
not exist and writes atomically:

```bash
bash "$DA" write "$REPORT" "$REPORT_JSON"
```

Write the companion markdown to `$(bash "$DA" path report-md "$SLUG")` with
the `Write` tool, following the format in
`$CLAUDE_PLUGIN_ROOT/references/output-formats.md`:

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
```

**Under `--in-workflow`, stop here** — the workflow owns the scaffold decision at
its own final gate. Print one more line, exactly this shape, as the last thing
the skill outputs:

```
ARTIFACT: <path>
```

`<path>` is the **absolute** path `bash "$DA" path report "$SLUG"` printed in
Step 2 — not a `<output_dir>/...` string assembled by hand. `output_dir` may be
configured relative or absolute, so a hand-built path is sometimes repo-relative
and sometimes not, and the reader cannot tell which it got.

The workflow reads that line to record the artifact, and `mark` relativizes it.
Invoking a skill returns no value, so the path travels through the conversation.

Without `--in-workflow`, offer the scaffold — and **fix the skill name while you
are in here.** The existing text says `deep:generate`, which resolves to nothing:
the skill directory is `deep-generate`, so the name is `deep:deep-generate`. A
user who accepts this offer today gets a dead invocation.

```
Want to use this report to scaffold a plugin component?
○  Run deep:deep-generate --from <path>
○  No thanks
```

If the user selects the first option, invoke `deep:deep-generate` with
`--from <path>`, where `<path>` is what `bash "$DA" path report "$SLUG"`
printed.
