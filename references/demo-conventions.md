# DEMO Project Conventions

## Jira Workflow States

| State       | Meaning |
|-------------|---------|
| Backlog     | Accepted into backlog; not yet in a sprint |
| In Progress | Actively being worked on |
| In Review   | PR open; awaiting code review |
| Done        | PR merged, DoD met |

## Commit Message Convention

All commits must include a `Jira-Issue` git trailer in the commit body:

```
Short summary line (imperative, under ~50 chars)

Optional extended description wrapping at 72 chars.

Jira-Issue: PROJ-1234
```

The trailer must be on its own line, separated from the body by a blank line.
The soft-warn hook fires if the trailer is absent from a `git commit` call.

## Branch Naming

```
user/<PROJ-KEY>-<short-description>
```

Examples:
- `user/PROJ-1234-fix-payment-processor-handler`
- `user/PROJ-891-readme-fixes`

The DEMO key in the branch name is the primary signal for issue association.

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
- Title should reference the DEMO key: `fix(payment-processor): PROJ-1234 fix payment processor routing`
- PR body should include a link to the Jira issue
- The jira-pr skill posts a comment on the Jira issue with the PR URL

## Agile Stance Configuration

The plugin behavior is controlled by `agile_stance` in `.claude/jira-workflow.local.json`:

| Stance       | Behavior |
|--------------|---------|
| `textbook`   | Enforces DoR, DoD, INVEST; corrects deviations with warnings |
| `pragmatic`  | Suggests best practices as defaults; never blocks |
| `structural` | Enforces issue format and quality gates; relaxed about sprint/ceremony process |

Default (if not set): `pragmatic`
