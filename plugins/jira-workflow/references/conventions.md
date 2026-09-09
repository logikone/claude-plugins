# Project Conventions

All project-specific values (project keys, branch prefix) come from
`.jira-workflow.json` at the repo root. `.jira-workflow.local.json` can
override them.

Below, `{jira_project}` stands for one of the configured `jira_projects`. If a
skill takes no explicit project, use `default_project` instead. `{user_prefix}`
stands for your configured `user_prefix`.

| File                        | Purpose                                                | Committed?      |
| --------------------------- | ------------------------------------------------------ | --------------- |
| `.jira-workflow.json`       | Shared project settings                                | Yes             |
| `.jira-workflow.local.json` | Per-developer overrides                                | No (gitignored) |
| `.jira-workflow.cache.json` | Cached Jira metadata (transitions, story-points field) | No (gitignored) |

Skills read transition IDs and the story-points field from this cache instead of
calling Jira's transition/field-metadata APIs repeatedly. It self-heals: when a skill
needs an entry that isn't cached yet, it looks it up live and writes the result back.

## Jira Workflow States

**The project's own workflow is authoritative, not this table.** These are
the state names the plugin's examples use; a real project may name them
differently, omit some, or add others. Resolve the actual states from the
transition cache (`jw-cache.sh transition get`) or, on a miss, from
`getTransitionsForJiraIssue`. Never gate behavior on a status name that
appears only here.

| State                   | Meaning                                    |
| ----------------------- | ------------------------------------------ |
| Backlog                 | Accepted into backlog; not yet in a sprint |
| In Progress             | Actively being worked on                   |
| In Review *(optional)*  | PR open; awaiting code review              |
| Done                    | PR merged, DoD met                         |

Many workflows have no review state at all and go `In Progress → Done`.
`jira-pr` skips its transition on those projects; `jira-done` accepts any
status the workflow gives a Done transition from, including `Backlog`.

For filtering rather than transitioning, prefer Jira's built-in
`statusCategory` field (`To Do` / `In Progress` / `Done`) over status names.
Every project has it, and it catches terminal statuses under other names —
`Declined`, `Won't Do`, `Rejected` — that a `status != Done` filter misses.

**One exception, deliberate: the backlog filters in `jira-groom` and
`jira-sprint-plan` stay name-based.** Both target *accepted, unscheduled*
work, and `statusCategory = "To Do"` is wider than that. Projects with a
pre-acceptance gate — `Proposed`, `Triage`, `Intake`, `Needs Triage` — put
those statuses in the To Do category too, so a category filter would pull
unaccepted requests into grooming and sprint planning, which is the opposite
of what either ceremony is for. DEMO is one of these: its real flow is
`Proposed → Backlog` (by automation) `→ In Progress → Done`. If your project
names its accepted-backlog status something other than `Backlog`, edit the
JQL in those two skills; there is no config key for it, because a wrong
default here silently corrupts a planning session rather than failing
loudly.

## Commit Message Convention

All commits must include a `Jira-Issue` git trailer in the commit body:

```
Short summary line (imperative, under ~50 chars)

Optional extended description wrapping at 72 chars.

Jira-Issue: {jira_project}-1234
```

Put the trailer on its own line, separated from the body by a blank line.
The soft-warn hook fires when a `git commit` call has no trailer.
Branches listed in `branch_excludes` in `.jira-workflow.json` are exempt.

## Branch Naming

```
{user_prefix}/{jira_project}-KEY-<short-description>
```

Set `user_prefix` in `.jira-workflow.local.json`. If it is not set, omit it:
use `{jira_project}-KEY-<short-description>`.

Examples (with `jira_project: MYPROJ`, `user_prefix: jsmith`):
- `jsmith/PROJ-1234-fix-handler`
- `jsmith/PROJ-891-readme-fixes`

The project key in the branch name is the primary signal for issue association.

## Issue Hierarchy

**The project's own issue-type set is authoritative, not this sketch.** These
are the type names the plugin's examples use. Resolve the real set with
`getJiraProjectIssueTypesMetadata`; `createJiraIssue` rejects a type the
project has not defined, so a name that appears only here is not safe to send.

```
Epic
└── Story / Bug / Task
    └── Subtask (use sparingly)
```

- Epics track feature-level initiatives
- Stories/Bugs/Tasks are sprint-plannable units
- Subtasks are only for parallelizable work within a single story

Real projects vary: an investigation type may be `Task`, `Discovery`, `Spike`,
or absent; `Incident`, `Support`, `Operations`, and `Vulnerability` are common
additions. Portfolio levels above Epic (`Program`, `Project`, `Strategic
Initiative`) exist in some sites and are not sprint-plannable units.

## PR ↔ Issue Linkage

When you open a PR:
- Reference the project key in the title: `fix(area): {jira_project}-1234 short description`
- Include a link to the Jira issue in the PR body
- The jira-pr skill posts a comment on the Jira issue with the PR URL

## Agile Stance Configuration

`agile_stance` in `.jira-workflow.json` controls plugin behavior
(override in `.jira-workflow.local.json` for a personal setting):

| Stance       | Behavior                                                                       |
| ------------ | ------------------------------------------------------------------------------ |
| `textbook`   | Enforces DoR, DoD, INVEST; corrects deviations with warnings                   |
| `pragmatic`  | Suggests best practices as defaults; never blocks                              |
| `structural` | Enforces issue format and quality gates; relaxed about sprint/ceremony process |

Default (if not set): `pragmatic`

## Jira Comment / Description Markup

Use plain prose with markdown-style structure (`-` bullets, `**bold**`,
`[text](url)` links, fenced code blocks). The Atlassian MCP renders this
correctly in Jira. This rule is the single source of truth. Skills that
post comments or descriptions (`jira-comment`, `jira-pr`, `jira-create`)
must follow it.

## Signal Hierarchy for Issue Association

To decide which Jira issue a session is associated with, weigh signals in
this order:

1. **Branch key** — a project key in the current branch name
   (e.g. `feat/PROJ-1234-foo`). Authoritative when present.
2. **Commit trailer keys** — `Jira-Issue: PROJ-XXXX` trailers on commits
   on this branch. Authoritative when present. Counts even for direct
   commits to `main` that carry a trailer.
3. **File-path keywords + conversation summary** — when neither signal
   above resolves a key, the analyzer builds a JQL search from path
   tokens, any `free_text` the user typed, and a `conversation_summary`
   the main agent wrote. This yields candidate issues to pick from, not
   a single authoritative key.

The main model writes the `conversation_summary` when git signals alone
cannot identify the work scope. Make it a 1–3 sentence summary: domain,
files involved, errors, and action verbs.
