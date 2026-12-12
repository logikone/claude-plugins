# Jira reads in Codex

Codex runs the seven Jira tools through a local MCP server. Start the server with `bun <plugin-root>/server/index.ts` from the workspace. The tools use the same project config, scripts, cache, and ranking rules as Claude Code. The Codex mirror lives under `$CODEX_HOME/jira-workflow/mirror`. The default Codex home is `~/.codex`.

Use the tools named `mcp__jira-workflow__issue_types`, `mcp__jira-workflow__review_fetch`, `mcp__jira-workflow__similar_issues`, `mcp__jira-workflow__parent_candidates`, `mcp__jira-workflow__chain_context`, `mcp__jira-workflow__superseded_scan`, and `mcp__jira-workflow__issue_brief`. A cache hit can answer in one call.

## Complete a host read

1. Call the workflow tool with its normal arguments.
2. Read the first text block. If it contains JSON with `status: "needs_atlassian"`, call the named Atlassian tool with its `arguments`.
3. Call the same workflow tool with `{"bridge":{"token":"<token>","result":<connector result>}}`. Pass the complete MCP result or the decoded Jira JSON body.
4. If the connector fails, send `{"bridge":{"token":"<token>","error":"<connector error>"}}`.
5. Repeat for each requested read. Use the final text or JSON status as the workflow result. A final `isError` marks a failed workflow call.

Each token answers one read and expires after ten minutes. Restart the workflow call if the server restarts or a token expires. For a failed hierarchy review, pass the complete failure as `previous` when it contains a `resume_token`. Each token permits one retry for that workspace, site, and project. Use the new token if the retry fails.

The server requests four read operations from the authenticated Atlassian app. For connector names and operation mappings, see [the Atlassian connector](atlassian-connector.md).

- `mcp__codex_apps__atlassian_getaccessibleatlassianresources` resolves the cloud ID.
- `mcp__codex_apps__atlassian_executeread` runs `listJiraProjectIssueTypesMetadata`. Use Atlassian discovery to verify the operation if your host requires it.
- `mcp__codex_apps__atlassian_searchjiraissuesusingjql` reads counts, pages, and hierarchy levels.
- `mcp__codex_apps__atlassian_getjiraissue` reads one issue.

In code mode, pass the connector result directly between tool calls. Keep full pages in local variables. Print only the completed workflow result. For example, this loop lists project issue types.

```js
const workflow = tools.mcp__jira_workflow__issue_types
const reads = {
  mcp__codex_apps__atlassian_executeread: tools.mcp__codex_apps__atlassian_executeread,
  mcp__codex_apps__atlassian_getaccessibleatlassianresources: tools.mcp__codex_apps__atlassian_getaccessibleatlassianresources,
  mcp__codex_apps__atlassian_searchjiraissuesusingjql: tools.mcp__codex_apps__atlassian_searchjiraissuesusingjql,
  mcp__codex_apps__atlassian_getjiraissue: tools.mcp__codex_apps__atlassian_getjiraissue,
}
let response = await workflow({ project: "PROJ" })
while (!response.isError) {
  let request
  try { request = JSON.parse(response.content[0].text) } catch { break }
  if (request.status !== "needs_atlassian") break
  const read = reads[request.tool]
  if (!read) throw new Error("Unknown host read")
  let bridge
  try { bridge = { token: request.token, result: await read(request.arguments) } }
  catch (error) { bridge = { token: request.token, error: String(error) } }
  response = await workflow({ bridge })
}
text(response)
```

Use the registered tool names from your host. Code mode can replace hyphens with underscores.

## Check a create

Before `mcp__codex_apps__atlassian_createjiraissue`, call `issue_types` with the exact project, cloud ID, proposed type, and thread ID. Codex supplies the current thread when the host supports tool metadata. Otherwise, read `CODEX_THREAD_ID` from the current session shell.

```json
{"project":"PROJ","cloud_id":"example.atlassian.net","validate_create":"Incident","thread":"<current thread ID>"}
```

Complete each host read. A decision of `deny` lists the valid types. Stop that create. A decision of `allow` lets the create proceed. A failed lookup returns `allow` with a warning. The check accepts case differences and refreshes a cached list once when it lacks the type.

The create hook consumes a matching decision once within two minutes. It matches the workspace, thread, site, project, and issue type. A direct create can pass from a positive cache hit for that site and project. A cold cache or an unknown type requires a preflight. If the connector fails during preflight, its warning permits one matching create. A failed create clears the site-specific type cache. Use `issue_types` with `refresh: true` to refresh it through the connector.

The hook entry point is `bun <plugin-root>/server/guard.ts`. It reads a `PreToolUse` or `PostToolUse` event from standard input. It acts only on the Atlassian create tool and the Atlassian read tool, in a workspace with a shared Jira config.

## Read warning

`hooks/codex.json` runs the same entry point after `mcp__codex_apps__atlassian_getjiraissue`. A wide read
(`view: full`, `view: evidence`, or `fields` with `*all`) that succeeded gets one hint in `additionalContext`.
The hint points to `issue_brief`. Codex shows it to the model as a developer message. The hook warns only when
`tool_response` is an object and `isError` is absent or `false`. Codex 0.169.0 runs no PostToolUse hook for
a failed call. The hook never denies a call, and any fault returns an empty result.
`dev/jira-workflow/read-warning-smoke.py` checks the delivery against the pinned Codex version.

## Verify the tool in Codex

Open a new Codex session in a configured workspace. Ask: "Use the jira-workflow issue_types tool to list issue types for my default project. Complete the Atlassian reads." The final result lists each type and its hierarchy level. Check the tool trace for the workflow tool and the Atlassian app. A cache hit needs only the workflow tool. Request a refresh to check the live connection.

For a fixture run, use `bun test ./server/protocol.bun.ts` from the plugin directory. The tests start a local MCP process and use recorded Jira results.
