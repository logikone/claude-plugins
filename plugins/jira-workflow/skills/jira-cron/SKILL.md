---
name: jira-cron
description: >
  Use when the user wants to schedule a jira-workflow task to run
  automatically on a recurring basis within their active Claude Code session —
  e.g. "remind me to run standup every morning", "schedule jira-groom weekly",
  "run sprint check every Friday", or "set up a recurring Jira check".
  Also handles listing and cancelling in-session schedules with --list / --cancel.
version: 0.1.0
argument-hint: "[skill-name | --list | --cancel <id>] [--at <schedule>] [--once] [--durable]"
allowed-tools: ["Bash", "Read"]
---

# Jira Cron — In-Session Scheduling

Schedules jira-workflow tasks to fire automatically on a repeating schedule
within the active Claude Code session using `CronCreate`. Jobs fire when the
REPL is idle. Use `--durable` to survive restarts (written to
`.claude/scheduled_tasks.json`). All recurring jobs auto-expire after 7 days.

> **Deferred tools.** `CronCreate`, `CronList`, and `CronDelete` are
> deferred-only — their schemas must be loaded via `ToolSearch` before the
> first call (e.g. `ToolSearch({query: "select:CronCreate,CronList,CronDelete"})`),
> otherwise invocation fails with `InputValidationError`.

**When to choose this over `/jira-workflow:jira-routine`:**
Use `jira-cron` for lightweight in-session reminders where you'll be actively
working in Claude Code. Use `jira-routine` for autonomous cloud agents that
must run whether or not Claude Code is open.

## Invocation

```
/jira-workflow:jira-cron standup --at "weekdays 9am"
/jira-workflow:jira-cron groom --at "fridays 4pm"
/jira-workflow:jira-cron sprint --at "every 2 hours"
/jira-workflow:jira-cron standup --at "weekdays 9am" --durable
/jira-workflow:jira-cron --list
/jira-workflow:jira-cron --cancel <job-id>
```

Arguments:
- `<skill-name>`: jira-workflow skill to schedule (`standup`, `groom`, `sprint`,
  `sprint-review`, `quality`, etc.)
- `--at <schedule>`: natural language schedule expression
- `--once`: fire once at the given time then auto-delete (one-shot reminder)
- `--durable`: persist across restarts via `.claude/scheduled_tasks.json`
- `--list`: show all active jira-workflow cron jobs in this session
- `--cancel <id>`: cancel a job by its ID (IDs shown by `--list`)

## Workflow

### --list

Call `CronList`. Filter to jira-workflow jobs (prompt contains `jira-workflow`).
Display as a table:

| ID | Skill | Schedule (readable) | Durable | Fires |
|----|-------|---------------------|---------|-------|

If no jira-workflow jobs exist, say so and suggest an example invocation.

### --cancel <id>

Call `CronDelete` with the provided job ID. Confirm cancellation with the skill
name (looked up from `CronList` before deleting).

### Schedule a skill

**Step 1 — Resolve config**

Read `jira_project` from `.jira-workflow.json` merged with
`.jira-workflow.local.json`:

```bash
CONFIG=$(cat .jira-workflow.json 2>/dev/null || echo '{}')
LOCAL=$(cat .jira-workflow.local.json 2>/dev/null || echo '{}')
echo "$CONFIG $LOCAL" | jq -s '.[0] * .[1]'
```

**Step 2 — Parse the schedule**

Convert the `--at` expression to a UTC 5-field cron. Determine the user's
timezone via `date +%Z` or the `TZ` env var. Convert local time to UTC.
Avoid :00 and :30 minutes unless the user names that exact time — nudge a
few minutes to avoid thundering-herd effects.

Common conversions (MDT = UTC-6 example):

| Expression           | UTC cron          |
|----------------------|-------------------|
| weekdays 9am         | `3 15 * * 1-5`    |
| fridays 4pm          | `7 22 * * 5`      |
| every 2 hours        | `0 */2 * * *`     |
| daily noon           | `13 18 * * *`     |
| mondays 8am          | `7 14 * * 1`      |

Always confirm the UTC conversion with the user before creating.

**Step 3 — Build the prompt**

The prompt that fires at schedule time must be a complete invocation.
Include the project key from config for skills that need it:

| Skill          | Prompt template                                          |
|----------------|----------------------------------------------------------|
| standup        | `/jira-workflow:jira-standup --since yesterday`          |
| groom          | `/jira-workflow:jira-groom`                              |
| sprint         | `/jira-workflow:jira-sprint`                             |
| sprint-review  | `/jira-workflow:jira-sprint-review`                      |
| quality        | `/jira-workflow:jira-quality <issue-key-if-known>`       |

If the user provided extra args, include them in the prompt.

**Step 4 — Confirm with user**

Before creating, show:
- Skill that will run and its prompt
- Human-readable schedule with UTC conversion confirmation
- Session-only or durable
- Auto-expiry warning: "This recurring job will auto-expire after 7 days.
  Re-run this command (with `--durable`) to renew it, or use
  `/jira-workflow:jira-routine` for a permanent cloud schedule."

**Step 5 — Create**

Call `CronCreate`:
- `cron`: UTC cron expression
- `prompt`: the constructed invocation string
- `recurring`: `true` (default) or `false` if `--once`
- `durable`: `true` if `--durable` flag present, else omit (defaults to `false`)

After creation, show the job ID and confirm. Remind the user:
- `/jira-workflow:jira-cron --list` to see all active jobs
- `/jira-workflow:jira-cron --cancel <id>` to remove a job
- Session-only jobs disappear when Claude Code closes
