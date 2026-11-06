---
name: jira-routine
description: >
  Use when the user wants a persistent, cloud-based recurring Jira workflow
  agent — e.g. "schedule a weekly sprint review", "set up a nightly standup
  prep", "automate Friday grooming reports", "run sprint review even when I'm
  not in Claude Code", or "create a Jira routine". Also handles listing and
  running existing routines via --list / --run.
version: 0.1.0
argument-hint: "[project-key] [skill-name | --list | --run <name>] [--at <schedule>] [--repo <url>] [--once <datetime>]"
allowed-tools: ["Bash", "Read"]
---

# Jira Routine — Cloud Agent Scheduling

This skill creates persistent remote Claude Code agent (CCR) routines. A
routine runs in Anthropic's cloud on a cron schedule, even when Claude Code is
not open. Each run starts a fresh, isolated session with a git checkout of your
repo and the Atlassian MCP connector for full Jira access.

**When to choose this over `/jira-workflow:jira-cron`:**
Use `jira-routine` when the task must run on its own on a schedule.
The task must run whether or not Claude Code is open (nightly grooming,
weekly sprint reviews).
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
  `standup`, `groom`, `sprint-plan`, etc.)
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

Read the merged config. `jw-config.sh` resolves from the project root (not the
caller's working directory) and normalizes the legacy `jira_project` key into
`jira_projects` + `default_project`:

```bash
JW="${CLAUDE_PLUGIN_ROOT}/scripts/jw-config.sh"
JIRA_PROJECTS=$(bash "$JW" get jira_projects | paste -sd, -)
DEFAULT_PROJECT=$(bash "$JW" resolve-project)
GITHUB_REPO=$(bash "$JW" get github_repo)
ROUTINE_ENV=$(bash "$JW" get routine_environment_id)
ROUTINE_MODEL=$(bash "$JW" get routine_model)
```

- Resolve the target project:
  - If the user gave a project key argument, use it. Reject it with an error if
    it is not in `jira_projects`.
  - Otherwise use `default_project`. If `default_project` is not in
    `jira_projects`, reject it the same way.
  - If none of `jira_projects`, `default_project`, or the legacy `jira_project` is
    set, fail with: "Set `jira_projects` and `default_project` in
    `.jira-workflow.json` before creating a routine."
- `github_repo`: optional. If absent and the skill needs git context (commit
  history, branch names), ask the user:
  "What is your GitHub repo URL? (e.g. `https://github.com/org/repo`)
  This is cloned into the remote agent each run for git context. You can
  also set `github_repo` in `.jira-workflow.json` to skip this prompt."
  If the skill only queries Jira (standup, groom), git context is optional.
  Offer to skip it.

If the user passes `--repo`, it overrides `github_repo` from config.

- `routine_environment_id` and `routine_model`: both belong to your own
  account, so no value ships with this skill. Each command above exits 1 when
  its key is unset. Resolve each unset value in this order:
  1. Load `RemoteTrigger` via `ToolSearch select:RemoteTrigger`. Call
     `{action: "list"}`. Read `job_config.ccr.environment_id` and
     `job_config.ccr.session_context.model` from the routines that the call
     returns. If they all hold one value, use it. If they differ, ask the user
     which one to use.
  2. If no routine exists, ask the user for the value. A model id must be one
     that the routine environment accepts.

  Set both keys in `.jira-workflow.local.json` to skip the lookup. Keep them
  out of the shared file, because a teammate's account has a different
  environment.

**Step 2 — Parse schedule**

For `--at`: convert natural language to a UTC 5-field cron. Get the current
timezone with `date +%Z` or the `TZ` env var. **Re-check the current time with
`date -u +%Y-%m-%dT%H:%M:%SZ` before you compute any timestamps.** The minimum
interval is 1 hour. Reject any tighter interval and explain why.

For `--once`: convert the user's local datetime to UTC RFC3339. Confirm the
resolved absolute time with the user before you create the routine. If the
resolved time is in the past, ask the user to clarify.

Avoid :00 and :30 minutes for recurring jobs unless the user names that
exact time.

**Step 3 — Build the remote agent prompt**

A remote agent starts with zero context, so the prompt must be fully
self-contained. Use this template, and customize it for each skill:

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

| Skill            | Add to prompt                                                                                                                                                                                                                                                                              |
| ---------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| sprint-review    | "Review the current sprint: velocity, completed vs committed, carry-over issues, team blockers."                                                                                                                                                                                           |
| standup          | "Summarize all in-progress and recently updated issues from the past 24 hours by assignee."                                                                                                                                                                                                |
| groom            | "Audit backlog issues: flag those missing descriptions, acceptance criteria, or estimates."                                                                                                                                                                                                |
| sprint-plan      | "Prepare sprint planning material: candidate issues ranked by priority and size."                                                                                                                                                                                                          |
| hierarchy-review | "Run the hierarchy review for the project. Stop at the first failure and post the failure line as a comment on the issue that hierarchy.review.report_issue names. On success, post the counts and the rendered plan there. When hierarchy.review.report_issue is unset, only print them." |

The hierarchy review needs the plugin scripts and `jq` in the routine environment, because a
script finds the problems. A routine that cannot find `jw-review.sh` posts the failure line and
stops. It never retries beyond the limits that the fetcher states. The review writes nothing to
Jira beyond that one comment.

**Step 4 — Confirm with user**

Before creating the routine, show a full summary:

```
Routine: jira-{skill}-{frequency}
Schedule: {human-readable} ({UTC cron})
Repo: {github_repo or "none — Jira-only"}
MCP: Atlassian (auto-included)
Model: {routine_model}
Environment: {routine_environment_id}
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
      "environment_id": "<routine_environment_id>",
      "session_context": {
        "model": "<routine_model>",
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

For a Jira-only routine with no `github_repo`, omit the `sources` array
entirely from `session_context`.

For `--once`, replace `cron_expression` with `run_once_at` (RFC3339 UTC).

**Step 6 — Confirm and link**

Show the created routine's ID and name. Output the management URL:
`https://claude.ai/code/routines/{routine_id}`

Remind the user:
- To delete a routine: `https://claude.ai/code/routines`
- To run it now: `/jira-workflow:jira-routine --run {name}`
- Routines persist indefinitely (no 7-day expiry, unlike `jira-cron`)
