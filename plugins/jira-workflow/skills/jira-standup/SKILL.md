---
name: jira-standup
description: >
  This skill should be used when the user asks for "my standup update",
  "what did I work on yesterday", "generate a standup", "what should I say
  at standup today", "summarize my sprint activity", or "standup".
version: 0.1.0
argument-hint: "[project-key] [PROJ-KEY | --sprint N | --since date | --all]"
allowed-tools: ["Bash", "Read"]
---

# Jira Standup Recap

Read [host instructions](../../references/hosts.md) before running this workflow.

Generate a standup update in Yesterday / Today / Blockers format. Use
recent Jira activity and git commits on active branches. Filter by issue,
sprint, or date range.

## Invocation

```
/jira-workflow:jira-standup
/jira-workflow:jira-standup --sprint 12
/jira-workflow:jira-standup PROJ-1234
/jira-workflow:jira-standup --since yesterday
```

Arguments:
- `--sprint N`: limit to a specific sprint
- `PROJ-XXXX`: focus on a single issue
- `--since <date>`: limit git log to commits after this date (default: yesterday)
- `--all`: include all issues in the active sprint, not only those assigned to me

## Workflow

### Step 1 — Gather Jira Activity

Resolve the target project. `resolve-project` returns the argument if the user
gave one, or `default_project` if not. It exits 2 if the project is not in
`jira_projects`:

```bash
bash "${JW_ROOT}/scripts/jw-config.sh" resolve-project [PROJ-KEY]
```
Fetch issues assigned to the current
user in the active sprint:
```jql
project = {project}
AND assignee = currentUser()
AND sprint in openSprints()
ORDER BY updated DESC
```

Call `searchJiraIssuesUsingJql`.

If `--all` is set, remove the `assignee` filter.
If `--sprint N` is set, resolve that sprint the way `jira-sprint-review`
Step 1 does. Replace `sprint in openSprints()` with `sprint = {sprint id}`.
If the user gave an issue key, fetch only that issue.

### Step 2 — Gather Git Activity

```bash
# On Monday, "yesterday" is Sunday — reach back to Friday so we don't drop
# the previous working day's commits.
if [ "$(date +%u)" = "1" ]; then
  SINCE="last Friday 00:00"
else
  SINCE="yesterday 00:00"
fi
git log --since="$SINCE" --format="%h %s%n%b" --all
```

Grep for `Jira-Issue:` trailers to map commits to project keys. Group
commits by issue.

### Step 3 — Build the Standup

Combine the data into the three-part format from
`$JW_ROOT/references/agile-practices.md`:

**Yesterday:**
List issues with commits or Jira transitions from the previous working day.
Format: `PROJ-XXXX — <summary>: <brief activity>`

**Today:**
List issues assigned to the user whose status is in the In Progress category
(commonly named "In Progress"). Flag any sprint issue not yet in that
category as "planned to start."

**Blockers:**
Surface issues that:
- Have been in the In Progress category for more than 2 days with no recent
  commits
- Have unresolved linked issues blocking them
- Have comments mentioning "blocked", "waiting on", "need help"

### Step 4 — Display and Offer Options

Present the standup and ask:
```
"What would you like to do with this?"

○  Copy to clipboard (show as formatted text)
○  Post to Jira as comments on each active issue
○  Nothing — just show it
```

If the user chooses to post to Jira, draft the comment for each issue. Confirm before
you write each one.

## Format

```
**Yesterday**
* PROJ-1234 — Fix payment processor routing: pushed PR #42, addressed review feedback
* PROJ-891 — README fixes: merged

**Today**
* PROJ-1234 — Fix payment processor routing: addressing final review comments
* PROJ-1050 — Starting investigation into queue polling timeout

**Blockers**
* None
```

## Reference Files

- **`$JW_ROOT/references/helper-scripts.md`** — `jw-config.sh`
  and `jw-cache.sh` contracts, including exit codes
- **`$JW_ROOT/references/agile-practices.md`** — Standup format,
  velocity signals
- **`$JW_ROOT/references/conventions.md`** — Commit trailer
  format for git parsing
