# Issue Templates & Formatting

These templates match an issue's shape, not a literal type name.
The type names below are the common ones. A project defines its own set, which
`jira-create` resolves from `listJiraProjectIssueTypesMetadata` (V1: `getJiraProjectIssueTypesMetadata`; see `references/atlassian-connector.md`). Match the
template to what the issue *is*. A `Discovery` or `Spike` type takes the Task
template, and an `Incident` takes the Bug template. Never pick a type because
a template here carries that type's name.

## User Story Format

All Story-type issues must follow this structure:

```
As a [type of user],
I want [to do something / a capability],
so that [I get some benefit / value].

## Acceptance Criteria

1. Given [context], when [action], then [outcome].
2. Given [context], when [action], then [outcome].
3. [Edge case]: [expected behavior].

## Notes / Context
[Optional: technical background, links, constraints]
```

## Bug Report Format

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
[Branch, cluster, node, service version if relevant]

## Notes
[Logs, screenshots, related issues]
```

## Task Format (for chores / technical work)

```
## Goal
[What this task accomplishes and why]

## Acceptance Criteria
1. [Verifiable outcome]
2. [Verifiable outcome]

## Notes
[Implementation hints, links, constraints]
```

## Epic Format

```
## Objective
[What this epic delivers at a business / product level]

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

## Strategic Initiative Format

```
## Purpose
[Why we invest in this area, in one or two sentences]

## KPIs
- [Measurable outcome and its target]

## Out of scope
- [What this initiative will not do]

## Decisions
[Each go/no-go decision, who made it, and when]
```

## Program Format

```
## Purpose
[The long-running outcome this program pursues]

## KPIs
- [KPI and its target]

## In scope
- [Work the program covers]

## Out of scope
- [Work the program does not cover]

## Decisions
[Key decisions, who made them, and when]
```

## Project Format

```
## Purpose
[Why this milestone matters]

## Deliverable
[What ships. Set the ship date in the Due date field.]

## In scope
- [Work the project covers]

## Out of scope
- [Work the project does not cover]

## Ends when
[The condition that closes the project]
```

These three formats follow the container rules in `hierarchy.md`. Put each label on its own line, because `Out of scope: text` on one line does not count. Record scope changes in the description, not only in a comment. Set the Due date field. The owner is the assignee.

## Jira Formatting Rules

`createJiraIssue`/`editJiraIssue` render body text as CommonMark
(`contentFormat: markdown`), not Jira wiki markup. Use GFM syntax:

- Bullet points: use `-` at start of line, NOT `*` (`*` starts bold, not a list item)
- Nested bullets: indent two spaces, then `-`
- Headers: `##`
- Inline code: backticks
- Do NOT use checkboxes in Jira body text
- Bold: `**bold**`
- Cross-references to other issues: markdown link format `[PROJ-1234](url)`, not bare keys
