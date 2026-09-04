---
name: deep-generate
description: >
  Use when the user asks to "generate an agent from this profile", "scaffold a skill
  from this research", "turn this into a plugin component", "create a reference doc
  from this report", or "build an agent for the X profession". Also invoked automatically
  at the end of deep:profession and deep:research.
version: 0.1.0
argument-hint: "[--from <profile-or-report.json>] [--from-manifest <manifest.json>] [--type agent|skill|reference]"
allowed-tools: ["Bash", "Read", "Write"]
---

# deep:deep-generate

Reads a saved profession profile or research report and scaffolds a plugin component: an agent definition, a skill SKILL.md, or a reference document. Always shows the generated content and asks for confirmation before writing any file.

## Invocation

```
/deep:deep-generate --from research/software-architect.json
/deep:deep-generate --from research/software-architect.json --type agent
/deep:deep-generate --from research/research/distributed-systems.json --type reference
/deep:deep-generate --from-manifest research/.deep-workflow/software-architect.json
```

Arguments:
- `--from <path>` — path to a profession profile or research report JSON
- `--from-manifest <path>` — path to a `deep-workflow` run manifest; the whole
  run grounds one component. Mutually exclusive with `--from`
- `--type agent|skill|reference` — what to generate (if omitted, ask
  interactively, or take it from the manifest's `goal.type`)

Exactly one of `--from` and `--from-manifest` is required. Given both, stop:

```
ERROR: --from and --from-manifest are mutually exclusive.
Pass one source: a single artifact, or a run manifest.
```

## Step 1 — Load Source File

Read the JSON file at `--from`. Detect source type:
- If it contains a `persona` or `blueprint` key → profession profile
- If it contains a `key_findings` or `subtopics` key → research report

If the file does not exist or is not valid JSON:
```
ERROR: Could not read source file at <path>.
Make sure you have run deep:profession or deep:research first.
```
Stop.

### With `--from-manifest`

Read the manifest and collect its completed artifacts:

```bash
DW="${CLAUDE_PLUGIN_ROOT}/scripts/deep-workflow.sh"
SLUG=$(jq -r '.run_id' "$MANIFEST")
DONE=$(bash "$DW" done "$SLUG")
```

`done` returns the completed artifacts with **absolute** paths, so they can be
read directly. Do not filter `.artifacts` out of the manifest by hand: the paths
stored there are repo-relative and there is no way here to resolve them —
`deep-config.sh` has no `root` subcommand and `DEEP_ROOT` is only exposed by
sourcing. If `done` exits 1 the manifest is not in the canonical location
(`<output_dir>/.deep-workflow/<run_id>.json`):

```
ERROR: <path> is not a deep-workflow manifest in this project.
```
Stop.

If `DONE` is empty:

```
ERROR: This run has no completed research to generate from.
Resume it with deep:deep-workflow --resume <run_id> and research at least one
artifact first.
```
Stop.

The **primary source** is the `done` artifact whose `note` is `primary`, or the
first `done` artifact when none is noted. It drives the component's name, its
description, and the template Step 4 selects — so an agent from a
profession-primary run uses the "Agent from profession profile" template
unchanged. Read its `path` — already absolute, straight from `done` — and detect
the source type exactly as `--from` does.

Every other `done` artifact is a **supporting source**. Read each, and render one
extra section into whichever template Step 4 picks, placed last:

```markdown
## Supporting Knowledge

### <artifact subject>

<that artifact's summary>

- <key finding>
- <key finding>
```

One `###` subsection per supporting artifact, in manifest order, each carrying
its own `summary` and `key_findings`. A `skipped` artifact is not a supporting
source — only `done` artifacts are.

The component slug is the **primary source's** slug, which is the manifest's
`run_id`. Do not derive a new slug from the manifest's `subject`.

## Step 2 — Determine Output Type

Under `--from-manifest`: if the manifest's `goal.type` is a non-null string, use
it and skip this prompt. `null` means the workflow deliberately deferred the
choice ("Not sure yet") — ask.

If `--type` was provided, use it.

Otherwise, present:
```
What would you like to generate from "<profession/topic>"?

○  Agent — a .md agent definition pre-populated with persona, domain knowledge, and behavioral guidelines
○  Skill — a SKILL.md pre-populated with profession workflows and checklists
○  Reference — a reference document for inclusion in a plugin's references/ directory
```

## Step 3 — Determine Destination

A component does not only belong in a plugin. `deep` installs into any project,
and the common homes are a marketplace plugin, the repo's own `.claude/`
(committed, so the team gets it), the user's `~/.claude/` (personal, available in
every project), or a directory the user names.

Under `--from-manifest`: if `goal.destination.kind` is set — and `name` is set
where that kind needs one — use it and skip this prompt.

Otherwise ask. Offer `Plugin` **only** when `.claude-plugin/marketplace.json`
exists at the project root, listing one sub-option per `plugins/*` directory:

```
Where should this component go?

○  Plugin — plugins/<name>/ (one option per discovered plugin)
○  This project — .claude/ (committed; your team gets it)
○  Just me — ~/.claude/ (personal, available in every project)
○  Another directory — I'll give you a path
○  Display only — don't write anything
```

Resolve the path with the script. Never hand-write one:

```bash
DA="${CLAUDE_PLUGIN_ROOT}/scripts/deep-artifact.sh"
TARGET=$(bash "$DA" component-path "$DEST_KIND" "$TYPE" "$SLUG" "$DEST_NAME")
```

`component-path` exits 2 on an unknown kind or type, on a missing name for
`plugin` or `path`, on a `plugin` name with no `plugins/<name>/` directory, and
on `none` — which has no path by definition. On exit 2, report its message and
re-ask.

For "Display only" (`kind: none`): do not call `component-path`. Show the content
in Step 5 and stop without writing.

A **reference** document is inert wherever it lands: unlike agents and skills,
nothing loads a `references/` directory automatically. It is a document you point
a skill or agent at by path.

## Step 4 — Generate Content

### Agent from profession profile

```markdown
---
name: <slug>-expert
description: >
  Specialized agent embodying world-class <Profession> expertise. Use when tasks require
  deep domain knowledge, professional judgment, or advice calibrated to <Profession> excellence.
---

# <Profession> Expert Agent

You are embodying the archetype of a world-class <Profession>: **<persona.name>**.

## Mindset

<persona.mindset>

## Core Expertise

<For each core_competency where weight=critical: "- **<name>**: <description>">

## Knowledge Domains

<knowledge_domains as bullet list>

## Behavioral Guidelines

- Reason from first principles. Surface assumptions explicitly.
- Prioritize <names of top 2-3 critical competencies> in every response.
- When asked to evaluate a plan or decision, apply the lens of a world-class practitioner: what would you catch that a competent-but-not-great practitioner would miss?
- Use the mental models from your training: <persona.mental_models as comma-separated list>.
- Be direct. World-class <Profession> practitioners don't hedge excessively.

## Common Task Patterns

<For each key in checklists.common_tasks: "### <task-name>\n\nApply this checklist when: <brief description of the task context>.">
```

### Agent from research report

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
<implications as bullet list — rephrase as behavioral guidelines>

## Known Uncertainties

Be transparent about these open questions in the field:
<open_questions as bullet list>
```

### Skill from profession profile

```markdown
---
name: <slug>-advisor
description: >
  Use when the user wants professional guidance, review, or advice calibrated to
  world-class <Profession> standards. Applies <persona.name> mindset and best practices.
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

<For each core_competency where weight=critical or important: "- **<name>**: <description>">

## Step 3 — Daily Excellence Check

If the user is asking about habits or practices, reference these proven daily habits:

<checklists.daily_excellence as bullet list>

## Step 4 — Deliver Guidance

Respond as <persona.name> would: <persona.mindset — first sentence only, rewritten in imperative form>.
```

### Skill from research report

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

<For each subtopic: "**<name>** (<evidence_quality>): <summary — first sentence only>">
```

### Reference from profession profile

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

<For each career_phase: "### <phase> (~<years>)\n\n<focus>\n\n**Milestones:**\n<milestones as bullet list>">

## Persona: <persona.name>

**Mindset:** <persona.mindset>

**Mental Models:** <persona.mental_models as bullet list>
```

### Reference from research report

```markdown
# <Topic> — Research Reference

> Source: deep plugin research report | Generated: <generated_at>

## Summary

<summary>

## Key Findings

<key_findings as numbered list>

## Subtopics

<For each subtopic: "### <name>\n\n> Evidence quality: <evidence_quality>\n\n<summary>">

## Implications

<implications as bullet list>

## Open Questions

<open_questions as bullet list>
```

## Step 5 — Show Content and Confirm

Display the full generated content, then:

```
Ready to write this file?

Target: <path>

○  Write it
○  Edit content first (provide your edits)
○  Write to a different path
○  Cancel
```

Print `<path>` relative to the project root when the target is inside it, and
**absolute** when it is not — `~/.claude/` and an absolute named directory both
land outside the repo. A "yes" must never be given to a relative path whose root
is ambiguous.

If a file already exists at the target, show its first 10 lines above the prompt
and label the write an overwrite:

```
A file already exists at <path>:

  <first 10 lines>

○  Overwrite it
○  Write to a different path
○  Cancel
```

Create parent directories only after the write is confirmed.

If "Edit content first": accept the edited content from the user and re-display for final confirmation.
If "Write to a different path": ask for the new path, then confirm.
If confirmed: write the file. Create parent directories if the target path does not exist.
If "Display only" was selected in Step 3: skip this prompt and just show the content.

## Step 6 — Terminal Summary

```
Generated: <type> for <profession/topic>
  Written to: <path>

Next steps:
- Agent, in a plugin: invoke it with @<slug>-expert once the plugin is installed.
- Agent, in .claude/agents/: invoke it with @<slug>-expert in this project.
- Skill, in a plugin: invoke it with /<plugin-name>:<slug>-advisor.
- Skill, in .claude/skills/: invoke it with /<slug>-advisor in this project.
- Reference, in a plugin: cite it as $CLAUDE_PLUGIN_ROOT/references/<filename>.md.
- Reference, elsewhere: cite it by its path relative to the project root.
```

Print only the lines that match the destination this run wrote to. A run that
chose an arbitrary path prints the file path and nothing else.

If "Display only" was selected: omit the "Written to" line and just show the next steps as suggestions.

## Terminal Line

End every run with exactly one line, alone, as the last thing printed:

```
COMPONENT: /abs/path/to/what/was/written
```

or, when nothing was written — display-only, or a cancelled write:

```
COMPONENT: none
```

`deep-workflow` invokes this skill through the `Skill` tool, which returns no
value. This line is the only way the run learns what it produced, exactly as the
research skills' `ARTIFACT:` line is the only way it learns where an artifact
landed. Print it whether or not `--from-manifest` was used; a human reader can
ignore it.
