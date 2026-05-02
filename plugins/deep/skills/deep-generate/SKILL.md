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

Reads a saved profession profile or research report and scaffolds a plugin component: an agent definition, a skill SKILL.md, or a reference document. Always shows the generated content and asks for confirmation before writing any file.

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

Read the JSON file at `--from`. Detect source type:
- If it contains a `persona` or `blueprint` key → profession profile
- If it contains a `key_findings` or `subtopics` key → research report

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

List all plugin directories found in `plugins/` and ask:

```
Which plugin should this be added to?

○  <plugin-name> (plugins/<plugin-name>/)
○  ... (one per discovered plugin)
○  Display only — don't write to a plugin (I'll place it manually)
```

For an existing plugin, target paths are:
- Agent: `plugins/<plugin-name>/agents/<slug>.md`
- Skill: `plugins/<plugin-name>/skills/<slug>/SKILL.md`
- Reference: `plugins/<plugin-name>/references/<slug>.md`

For "Display only": show the content and stop after Step 5 without writing.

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

Target: <full path>

○  Write it
○  Edit content first (provide your edits)
○  Write to a different path
○  Cancel
```

If "Edit content first": accept the edited content from the user and re-display for final confirmation.
If "Write to a different path": ask for the new path, then confirm.
If confirmed: write the file. Create parent directories if the target path does not exist.
If "Display only" was selected in Step 3: skip this prompt and just show the content.

## Step 6 — Terminal Summary

```
Generated: <type> for <profession/topic>
  Written to: <path>

Next steps:
- Agent: The agent is now available in <plugin-name>. Invoke it with @<slug>-expert in Claude Code.
- Skill: The skill is now available as <plugin-name>:<slug>-advisor. Invoke it with /<plugin-name>:<slug>-advisor.
- Reference: Reference this file in any skill or agent via $CLAUDE_PLUGIN_ROOT/references/<filename>.md.
```

If "Display only" was selected: omit the "Written to" line and just show the next steps as suggestions.
