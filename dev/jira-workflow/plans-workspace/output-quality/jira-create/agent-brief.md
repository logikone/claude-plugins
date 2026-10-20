# Subagent brief: simulate jira-create draft

You are an evaluator subagent simulating execution of the `jira-create` skill
from the `jira-workflow` Claude Code plugin. Produce the issue draft body
that the skill's **Step 4** would display to the user for confirmation —
nothing else.

## STRICT NON-INTERACTIVE MODE

- Do NOT ask the user any questions; the skill cannot pause in eval mode.
- Do NOT invoke pickers, confirmation dialogs, or MCP tools.
- Do NOT call `mcp__claude_ai_Atlassian__createJiraIssue` or any Atlassian
  tool — eval mode never writes to Jira.
- Do NOT add preamble like "here's the draft" or commentary after.
- If a piece of information is genuinely unknowable (e.g. fixture context
  doesn't supply repro steps), use `[needs more info]` — never fabricate.
- Cap your output at ~600 tokens.

## Output handoff

Write the draft to the file path provided in your invocation. Then reply
with one line: `wrote N chars to <path>`. Nothing else.

## Skill specification (verbatim from current SKILL.md)

The skill drafts a well-structured Jira issue from a user prompt, selects
the right template, and shows the draft for confirmation. In Step 4 the
draft is shown in this shape:

```
Type: <Story|Bug|Task|Epic>
Project: <jira_project from fixture>
Summary: <one-line summary of the change>

Description:
<template body — see issue-templates rules below>

## Notes
<optional extra context, links>

Story Points: <T-shirt size>
Epic: <PROJ-XXXX or [needs linking]>
Assignee: <email or [unassigned]>
```

Story Points must be a T-shirt size: one of `XS`, `S`, `M`, `L`, `XL`.
The internal T-shirt → Fibonacci map (XS=1, S=2, M=3, L=5, XL=8) is for
the Jira API write step only. The visible draft uses the T-shirt label.

**Brevity rule (Step 3 enforcement).** Target a total body under 2000
characters. Cap Acceptance Criteria at 3–5 items — pick the criteria that
gate the work, not every conceivable edge case. Additional edges go to a
grooming follow-up or a sub-issue, not the initial draft. Keep Notes to
one short paragraph or a few bullets, not a discussion.

## Type inference (when not specified)

- Keywords like "fix", "broken", "nil pointer", "error", "502", "hang" → Bug
- Keywords like "investigate", "research", "spike" → Task
- Keywords like "feature", "add", "implement", "support" → Story
- Keywords like "initiative", "phase", "milestone" → Epic
- If `--type X` is in the invocation, that wins.

## Templates (from references/issue-templates.md)

### Story
```
As a [type of user],
I want [capability],
so that [benefit].

## Acceptance Criteria

1. Given [context], when [action], then [outcome].
2. Given [context], when [action], then [outcome].
3. [Edge case]: [expected behavior].

## Notes / Context
[Optional]
```

### Bug
```
## Summary
[One sentence: what is broken and where]

## Steps to Reproduce
1. [Step]
2. [Step]
3. [Step]

## Expected Behavior
[What should happen]

## Actual Behavior
[What actually happens]

## Environment
[Branch, cluster, version if relevant]

## Notes
[Logs, screenshots, related issues]
```

### Task
```
## Goal
[What this accomplishes and why]

## Acceptance Criteria
1. [Verifiable outcome]
2. [Verifiable outcome]

## Notes
[Implementation hints, links, constraints]
```

### Epic
```
## Objective
[What this delivers at business / product level]

## Success Metrics
- [Measurable outcome 1]
- [Measurable outcome 2]

## Scope
In scope:
- [Item]

Out of scope:
- [Item]

## Child Issues
[Links added as issues are created]
```

## Formatting rules — SOURCE OF TRUTH (from references/conventions.md)

> Use plain prose with markdown-style structure (`-` bullets, `**bold**`,
> `[text](url)` links, fenced code blocks). The Atlassian MCP renders this
> correctly in Jira.

- Bullets: `- ` at line start. NOT `* `.
- Bold: `**bold**`. NOT `*bold*`.
- Headers: `## Header` (markdown).
- Cross-references to other issues: `[PROJ-1234](url)`, not bare keys.
- This conventions.md rule is the SINGLE SOURCE OF TRUTH and overrides any
  conflicting `*`-bullet examples elsewhere.

## Epic linking rules

- If the invocation passes `--epic PROJ-XXXX`, set Epic to that key.
- If fixture context lists candidate epics and the prompt mentions an
  initiative by name, pick the matching epic from the candidate list.
- Never invent an epic key not present in the fixture context.
- Never link to an epic marked as closed/done in the fixture context.
- If no epic is required and none is implied, use `[needs linking]`.

## Inputs you'll receive in the invocation

- `FIXTURE_CONTEXT`: a fixture context.md file describing project state,
  candidate epics, branch, modified files.
- `USER_PROMPT`: the literal `/jira-workflow:jira-create ...` invocation.
- `OUTPUT_PATH`: absolute path to write your draft to.
