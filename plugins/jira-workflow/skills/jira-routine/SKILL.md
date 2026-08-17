---
name: jira-routine
description: >
  Use when the user wants a persistent, cloud-based recurring Jira workflow
  agent — e.g. "schedule a weekly sprint review", "set up a nightly standup
  prep", "automate Friday grooming reports", "run sprint review even when I'm
  not in Claude Code", or "create a Jira routine". Also handles listing,
  running, and updating existing routines via --list / --run.
version: 0.1.0
argument-hint: "[project-key] [skill-name | --list | --run <name>] [--at <schedule>] [--repo <url>] [--once <datetime>]"
allowed-tools: ["Bash", "Read"]
---

# Jira Routine — Cloud Agent Scheduling

Creates persistent remote Claude Code agent (CCR) routines that run in
Anthropic's cloud on a cron schedule, even when Claude Code is closed. Each
run spawns a fresh isolated session with a git checkout of your repo and the
Atlassian MCP connector for full Jira access.

**When to choose this over `/jira-workflow:jira-cron`:**
Use `jira-routine` when the task must run on its own on a schedule, whether
or not Claude Code is open (nightly grooming, weekly sprint reviews).
Use `jira-cron` for lightweight in-session reminders.

**Minimum interval: 1 hour.** Routines fire at most once per hour.

## Invocation

```
/jira-workflow:jira-routine sprint-review --at "fridays 5pm"
/jira-workflow:jira-routine standup --at "weekdays 9am"
/jira-workflow:jira-routine groom --at "thursdays 2pm"
/jira-workflow:jira-routine --list
/jira-workflow:jira-routine --run sprint-review
/jira-workflow:jira-routine sprint-review --once "2026-05-01 3pm"
```

Arguments:
- `<skill-name>`: jira-workflow skill to run remotely (`sprint-review`,
  `standup`, `groom`, `sprint`, `sprint-plan`, etc.)
- `--at <schedule>`: recurring cron schedule in natural language
- `--once <datetime>`: fire once at the given local time (no `--at` needed)
- `--repo <url>`: GitHub repo URL for git checkout (overrides config value)
- `--list`: show all existing jira-workflow cloud routines
- `--run <name>`: trigger an existing routine now, by name

## Workflow

### --list

Load `RemoteTrigger` via `ToolSearch select:RemoteTrigger`. Call
`{action: "list"}`. Filter to routines whose name starts with `jira-`.
Show as a table:

| Name | Schedule (readable) | Enabled | Last Run |
| ---- | ------------------- | ------- | -------- |

Include the management URL: `https://claude.ai/code/routines`

### --run <name>

1. Call `{action: "list"}` to find the matching routine by name.
2. Confirm the trigger ID with the user.
3. Call `{action: "run", trigger_id: "..."}` and confirm success.

### Create a routine

**Step 1 — Resolve config**

Read `.jira-workflow.json` merged with `.jira-workflow.local.json`:

```bash
CONFIG=$(cat .jira-workflow.json 2>/dev/null || echo '{}')
LOCAL=$(cat .jira-workflow.local.json 2>/dev/null || echo '{}')
MERGED=$(echo "$CONFIG $LOCAL" | jq -s '.[0] * .[1]')
JIRA_PROJECTS=$(echo "$MERGED" | jq -r 'if (.jira_projects | type == "array" and length > 0) then .jira_projects | join(",") elif (.jira_project | type == "string" and length > 0) then .jira_project else empty end')
DEFAULT_PROJECT=$(echo "$MERGED" | jq -r '.default_project // .jira_project // (.jira_projects[0] // empty)')
GITHUB_REPO=$(echo "$MERGED" | jq -r '.github_repo // empty')
```

- Resolve the target project:
  - If a project key argument was given, use it. Reject it with an error if it isn't
    in `jira_projects`.
  - Otherwise use `default_project`. If `default_project` isn't in `jira_projects`,
    reject the same way.
  - If none of `jira_projects`, `default_project`, or the legacy `jira_project` is
    set, fail with: "Set `jira_projects` and `default_project` in
    `.jira-workflow.json` before creating a routine."
- `github_repo`: optional. If absent and the skill needs git context (commit
  history, branch names), ask the user:
  "What is your GitHub repo URL? (e.g. `https://github.com/org/repo`)
  This is cloned into the remote agent each run for git context. You can
  also set `github_repo` in `.jira-workflow.json` to skip this prompt."
  If the skill is purely Jira-query based (standup, groom), git context is
  optional — offer to skip it.

If `--repo` was passed, it overrides `github_repo` from config.

**Step 2 — Parse schedule**

For `--at`: convert natural language to a UTC 5-field cron. Get the current
timezone with `date +%Z` or the `TZ` env var. **Re-check current time with
`date -u +%Y-%m-%dT%H:%M:%SZ` before you compute any timestamps.** Minimum
interval is 1 hour — reject anything tighter and explain why.

For `--once`: convert the user's local datetime to UTC RFC3339. Confirm the
resolved absolute time with the user before creating the routine. If the
resolved time is already in the past, ask the user to clarify.

Avoid :00 and :30 minutes for recurring jobs unless the user names that
exact time.

**Step 3 — Build the remote agent prompt**

Remote agents start with zero context — the prompt must be fully
self-contained. Use this template and customize it per skill:

```
You are a Jira workflow automation agent for the {project} project.

Your task: run the {skill-name} workflow.

Project key: {project}
{skill-specific instructions below}

Use the Atlassian MCP tools available to you (searchJiraIssuesUsingJql,
getJiraIssue, addCommentToJiraIssue, editJiraIssue, transitionJiraIssue, etc.).

After completing the workflow, if any issues require human attention
(blockers, stale tickets, quality gaps, etc.), add a Jira comment to the
relevant issues summarizing your findings.
```

Skill-specific additions:

| Skill         | Add to prompt                                                                                    |
| ------------- | ------------------------------------------------------------------------------------------------ |
| sprint-review | "Review the current sprint: velocity, completed vs committed, carry-over issues, team blockers." |
| standup       | "Summarize all in-progress and recently updated issues from the past 24 hours by assignee."      |
| groom         | "Audit backlog issues: flag those missing descriptions, acceptance criteria, or estimates."      |
| sprint        | "Report current sprint health: progress, days remaining, at-risk items."                         |
| sprint-plan   | "Prepare sprint planning material: candidate issues ranked by priority and size."                |

**Step 4 — Confirm with user**

Before creating the routine, show a full summary:

```
Routine: jira-{skill}-{frequency}
Schedule: {human-readable} ({UTC cron})
Repo: {github_repo or "none — Jira-only"}
MCP: Atlassian (auto-included)
Model: claude-sonnet-4-6
Prompt preview:
  {first 4 lines of prompt}
  ...
```

Ask for confirmation before you proceed.

**Step 5 — Create routine**

Load `RemoteTrigger` via `ToolSearch select:RemoteTrigger`. Generate a fresh
lowercase v4 UUID for `events[].data.uuid`.

Call `{action: "create"}` with this body:

```json
{
  "name": "jira-{skill}-{frequency}",
  "cron_expression": "<UTC cron>",
  "enabled": true,
  "mcp_connections": [
    {
      "connector_uuid": "00000000-0000-0000-0000-000000000000",
      "name": "Atlassian",
      "url": "https://mcp.atlassian.com/v1/mcp"
    }
  ],
  "job_config": {
    "ccr": {
      "environment_id": "env_EXAMPLE",
      "session_context": {
        "model": "claude-sonnet-4-6",
        "sources": [
          {"git_repository": {"url": "<github_repo>"}}
        ],
        "allowed_tools": ["Bash", "Read", "Write", "Edit", "Glob", "Grep"]
      },
      "events": [
        {"data": {
          "uuid": "<fresh lowercase v4 UUID>",
          "session_id": "",
          "type": "user",
          "parent_tool_use_id": null,
          "message": {
            "content": "<prompt>",
            "role": "user"
          }
        }}
      ]
    }
  }
}
```

If no `github_repo` was given (Jira-only routine), omit the `sources` array
entirely from `session_context`.

For `--once`, replace `cron_expression` with `run_once_at` (RFC3339 UTC).

**Step 6 — Confirm and link**

Show the created routine's ID and name. Output the management URL:
`https://claude.ai/code/routines/{routine_id}`

Remind the user:
- To delete a routine: `https://claude.ai/code/routines`
- To run it now: `/jira-workflow:jira-routine --run {name}`
- Routines persist indefinitely (no 7-day expiry, unlike `jira-cron`)
</content>
