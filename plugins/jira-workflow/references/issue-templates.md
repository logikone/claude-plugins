# Issue Templates & Formatting

**These templates are keyed to an issue's shape, not to a literal type name.**
The type names below are the common ones; a project defines its own set, which
`jira-create` resolves from `getJiraProjectIssueTypesMetadata`. Match the
template to what the issue *is* — a `Discovery` or `Spike` type takes the Task
template, an `Incident` takes the Bug template. Never pick a type because a
template here is named after it.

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
