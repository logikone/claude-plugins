# Codex scheduling

## Remind the active thread

Resolve the project with jw-config.sh. Read CODEX_THREAD_ID from the active
shell. Find the plugin tool named session_schedule. Pass the thread UUID to
each call. For list, use action `list`. For cancel, list this thread's jobs,
match the requested ID, and pass it with action `cancel`.

For create, show the user the project, skill, UTC cron, next local firing
time, and seven-day expiry. After confirmation, call the tool. For example:

```json
{"action":"create","thread":"<current thread UUID>","skill":"standup","project":"PROJ","cron":"0 15 * * 1-5","once":false,"durable":false}
```

The local server uses Bun's cron parser and queues the skill in that thread.
A session reminder expires when that server stops. A durable reminder resumes
when the plugin starts again. It coalesces missed occurrences into one reminder. A client
that stops before delivery releases its claim after two minutes. If it stops
after queueing but before recording success, a retry can repeat the same
reminder ID. Check that ID before repeating an action. A delivery error appears in the list. Cancel the failed reminder
and recreate it after resolving the error. Use a cloud routine for a job
that must run after the client closes.

## Run after the client closes

Use the saved OpenAI agent in JW_ROUTINE_AGENT_ID and a project API key in
OPENAI_API_KEY. The remote agent needs the plugin, an authenticated Jira
connector, and access to the requested repository. Check the agent and its
environment with the user before scheduling. The local Codex login does
not grant the remote agent these capabilities.

Resolve the project, schedule and prompt as in jira-routine. Include the
requested repository in the prompt. Select a provisioned environment that
can access it. Omit the environment only when the default OpenAI-hosted
sandbox meets the task's needs. Show the user the agent, environment,
repository, prompt, timezone, and next run. After confirmation, pass one
JSON object on stdin to the installed helper:

```bash
bun "$JW_ROOT/scripts/codex-routine.ts" create < confirmed-routine.json
```

```json
{"name":"jira-weekly-standup","expression":"0 9 * * 1","timezone":"America/Denver","prompt":"Run jira-workflow:jira-standup for PROJ."}
```

For a single run, replace expression and timezone with a future Unix time
in seconds in run_at. For a configured sandbox, supply the Agents API
environment object in environment. Use the helper's list action to find a
routine by name. If several names match, ask which ID to use. For run or
cancel, confirm the ID, then pass `{"id":"auto_…"}` on stdin. Report the
returned invocation ID on run. A queued invocation still needs to execute.

The service stores the schedule and starts a new session for each run.
See [scheduled automations](https://developers.openai.com/api/docs/guides/agents-api/sessions/automations).
