# Run a workflow in Claude Code or Codex

Resolve the installed plugin directory from the path of the active skill.
From `skills/<skill>/SKILL.md`, go up two directories from the directory
containing the file. For each shell call, set `JW_ROOT` to that absolute
plugin directory in the same shell. Run the helper from the user's checkout.
In references, substitute that directory for `$JW_ROOT` when opening a file.
Do not use the current working directory to locate the plugin.

Claude Code supplies the agents, slash commands and deferred tools named in
the workflows. In Codex, invoke a named skill from the active skill catalog,
use the shell and file tools provided by the host, and ask through the
available question prompt. Ask in chat when the prompt is unavailable.
Keep the choices, confirmation steps and Jira operations in the workflow.

Use the host's signed-in Atlassian connector. For direct Jira operations,
follow [the connector reference](atlassian-connector.md). For the seven
jira-workflow tools on Codex, follow [the data bridge](codex-data-bridge.md).
Match the operation name against the discovered tools, including any host
namespace. Continue each pending read until the workflow tool returns its
final result.

Before a Codex create call, run `issue_types` with `project`, `cloud_id`,
and the requested type name in `validate_create`. The host supplies the
thread ID. If needed, pass the current shell's `CODEX_THREAD_ID` as `thread`. Complete any connector
reads it requests. A deny decision ends the create and lists valid types.
An unverified decision carries a warning. Show it and preserve the workflow's
existing create confirmation. On allow, submit the confirmed create once.
