# jira-workflow

A Claude Code plugin for full Jira lifecycle management with Agile/Scrum best
practices baked in. Handles issue discovery, quality gates, sprint management,
state transitions, and scrum master ceremonies — all draft-first, confirm before
writing.

## Prerequisites

- Claude Code with the **Atlassian MCP** integration configured (provides all
  `mcp__claude_ai_Atlassian__*` tools used internally)
- `git`, `gh` (GitHub CLI), and `jq` available on `$PATH`
- A DEMO Jira project with states: Backlog → In Progress → In Review → Done

## Installation

```bash
cc --plugin-dir ~/Source/jira-workflow
```

Or copy to a project-local plugin directory to limit scope to one repo.

## Configuration

Copy `settings.example.md` to `.claude/jira-workflow.local.json` and adjust:

```markdown
## Jira Workflow Settings
jira_project: MYPROJ
agile_stance: pragmatic    # textbook | pragmatic | structural
points_scale: tshirt       # tshirt | fibonacci | linear | none
sprint_auto_add: false     # true to skip sprint-add confirmation
```

This file is gitignored — settings are personal.

## Skills (slash commands)

### Workflow

| Command                                     | Purpose                                                  |
|---------------------------------------------|----------------------------------------------------------|
| `/jira-workflow:jira-start [PROJ-KEY]`       | All-in-one kickoff: quality check, sprint, → In Progress |
| `/jira-workflow:jira-find [text]`           | Find the Jira issue for current work context             |
| `/jira-workflow:jira-create [description]`  | Create a well-structured issue from a prompt             |
| `/jira-workflow:jira-pr [PROJ-KEY] [PR-URL]` | Transition → In Review + post PR comment                 |
| `/jira-workflow:jira-done [PROJ-KEY]`        | Verify DoD and transition → Done                         |

### Individual Controls

| Command                                            | Purpose                                               |
|----------------------------------------------------|-------------------------------------------------------|
| `/jira-workflow:jira-quality [PROJ-KEY]`            | On-demand quality / DoR check                         |
| `/jira-workflow:jira-sprint [PROJ-KEY]`             | Add or remove from active sprint                      |
| `/jira-workflow:jira-transition [PROJ-KEY] [state]` | Manual state transition                               |
| `/jira-workflow:jira-comment [PROJ-KEY] [text]`     | Post a comment on an issue                            |
| `/jira-workflow:jira-standup`                      | Generate standup recap (Yesterday / Today / Blockers) |

### Scrum Master Ceremonies

| Command                             | Purpose                                                 |
|-------------------------------------|---------------------------------------------------------|
| `/jira-workflow:jira-sprint-plan`   | Sprint planning: backlog review, capacity, draft sprint |
| `/jira-workflow:jira-sprint-review` | Sprint review: velocity, carryover, retro signals       |
| `/jira-workflow:jira-groom`         | Backlog grooming: find and fix quality gaps in bulk     |

All commands omit the `[PROJ-KEY]` argument and fall back to the current branch
name if you're already on a feature branch.

## Automatic Hooks

Three hooks fire silently in the background:

**Commit validator** (`PostToolUse/Bash`) — After a `git commit`, soft-warns
if the commit body has no `Jira-Issue: PROJ-XXXX` trailer. Suggests the key
extracted from your branch name.

**Branch detector** (`PostToolUse/Bash`) — After `git checkout -b` or
`git branch`, extracts any DEMO key from the branch name and suggests running
`jira-start` to kick off the full workflow.

**Context monitor** (`UserPromptSubmit`) — On every prompt, injects a compact
git context block (branch, commit trailers, modified files). Claude uses its
judgment to decide when enough work context has accumulated to offer a Jira
issue association — not on trivial or first-message exchanges. When it does
offer, it presents a picker:

```
No Jira issue detected — what would you like to do?
  ○  Find or create using current context
  ○  I have the key (type PROJ-XXXX)
  ○  Skip for now
  + Other (type a description to search by)
```

Selecting "Skip for now" suppresses the hook for the rest of the session.

## Commit Convention

Add a `Jira-Issue` trailer to every commit body:

```
Fix payment processor routing for hardware events

Brief explanation of why this change was made.

Jira-Issue: PROJ-1234
```

The commit-validator hook reminds you when it's missing.

## Branch Naming

```
user/<PROJ-KEY>-<short-description>
```

Example: `user/PROJ-1234-fix-payment-processor-handler`

## Agile Stances

| Stance       | Behavior                                                                    |
|--------------|-----------------------------------------------------------------------------|
| `textbook`   | Enforces DoR/DoD/INVEST. Blocks workflows until gaps are resolved.          |
| `pragmatic`  | Suggests best practices. Warns on gaps but never blocks. *(default)*        |
| `structural` | Enforces issue format (description, AC) only. Relaxed about sprint process. |

## Story Point Scale

Default scale is T-shirt sizing:

| T-Shirt | Fibonacci | Effort                           |
|---------|-----------|----------------------------------|
| XS      | 1         | < 1 hour                         |
| S       | 2         | Half a day                       |
| M       | 3         | 1 day                            |
| L       | 5         | 2–3 days                         |
| XL      | 8         | Full sprint — consider splitting |

## Reference Files

The `references/` directory contains the canonical knowledge the plugin uses:

- `agile-practices.md` — DoR, DoD, INVEST, standup format, velocity, retro signals
- `issue-templates.md` — User story, bug, task, epic templates + Jira formatting rules
- `point-scale.md` — T-shirt sizing guide and estimation principles
- `conventions.md` — DEMO state names, commit trailer format, branch naming

Edit these files to tune the plugin's behavior for your team's conventions.
