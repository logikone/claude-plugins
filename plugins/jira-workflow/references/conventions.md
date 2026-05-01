# Project Conventions

All project-specific values (project key, branch prefix, etc.) come from
`.jira-workflow.json` at the repo root, optionally overridden by
`.jira-workflow.local.json`. References to `{jira_project}` and `{user_prefix}`
below should be substituted from those config files.

## Jira Workflow States

| State       | Meaning                                    |
|-------------|--------------------------------------------|
| Backlog     | Accepted into backlog; not yet in a sprint |
| In Progress | Actively being worked on                   |
| In Review   | PR open; awaiting code review              |
| Done        | PR merged, DoD met                         |

## Commit Message Convention

All commits must include a `Jira-Issue` git trailer in the commit body:

```
Short summary line (imperative, under ~50 chars)

Optional extended description wrapping at 72 chars.

Jira-Issue: {jira_project}-1234
```

The trailer must be on its own line, separated from the body by a blank line.
The soft-warn hook fires if the trailer is absent from a `git commit` call.
Branches listed in `branch_excludes` in `.jira-workflow.json` are exempt.

## Branch Naming

```
{user_prefix}/{jira_project}-KEY-<short-description>
```

`user_prefix` is set in `.jira-workflow.local.json` (per-developer, not
committed). If omitted, use just `{jira_project}-KEY-<short-description>`.

Examples (with `jira_project: MYPROJ`, `user_prefix: jsmith`):
- `jsmith/PROJ-1234-fix-handler`
- `jsmith/PROJ-891-readme-fixes`

The project key in the branch name is the primary signal for issue association.

## Issue Hierarchy

```
Epic
└── Story / Bug / Task
    └── Subtask (use sparingly)
```

- Epics track feature-level initiatives
- Stories/Bugs/Tasks are sprint-plannable units
- Subtasks are only for parallelizable work within a single story

## PR ↔ Issue Linkage

When opening a PR:
- Title should reference the project key: `fix(area): {jira_project}-1234 short description`
- PR body should include a link to the Jira issue
- The jira-pr skill posts a comment on the Jira issue with the PR URL

## Agile Stance Configuration

The plugin behavior is controlled by `agile_stance` in `.jira-workflow.json`
(or `.jira-workflow.local.json` for personal override):

| Stance       | Behavior                                                                       |
|--------------|--------------------------------------------------------------------------------|
| `textbook`   | Enforces DoR, DoD, INVEST; corrects deviations with warnings                   |
| `pragmatic`  | Suggests best practices as defaults; never blocks                              |
| `structural` | Enforces issue format and quality gates; relaxed about sprint/ceremony process |

Default (if not set): `pragmatic`

## Jira Comment / Description Markup

Use plain prose with markdown-style structure (`-` bullets, `**bold**`,
`[text](url)` links, fenced code blocks). The Atlassian MCP renders this
correctly in Jira. This is the single source of truth — skills posting
comments or descriptions (e.g. `jira-comment`, `jira-pr`, `jira-create`)
should align with this rule.
