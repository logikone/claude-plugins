# The Atlassian connector

In Codex, use the connected Atlassian app. Look up each operation in the host
tool catalog. The Codex app uses the V2 inputs and runners in this reference.
Read the tool schema before calling it. Unwrap the MCP text or structured
result, then read its `data` object. A get returns the issue directly. A search
returns an `issues` array. Continue with `nextPageToken` until `isLast` or
the cursor ends. A count returns `totalCount`. When a workflow needs the
issue type hierarchy, request `view: "full"` and name the required fields.
Translate these shapes when a step below shows Claude's `issues.nodes` or
`pageInfo.endCursor`.

Claude Code skills and the mod reach Jira through a claude.ai connector. Two connectors exist, and a
person has one of them. Atlassian replaced the first with the second, and the first stops
working on 2027-03-01.

| | V2 | V1 |
| --- | --- | --- |
| Server name | `claude.ai Atlassian MCP` | `claude.ai Atlassian` |
| Tool prefix | `mcp__claude_ai_Atlassian_MCP__` | `mcp__claude_ai_Atlassian__` |

A skill names an operation by its bare name, such as `getJiraIssue`. The tool to call is that
name with the prefix of the connected connector. The mod tries the V2 server first, and then
the V1 server. It needs no setting.

## Before the first Jira call

In Claude Code, the Atlassian tools and the jira-workflow tools are deferred. A call to a deferred
tool fails until its schema loads, and each failure costs a turn. A skill that calls Jira therefore
starts with one `ToolSearch` call that selects every tool it needs. The skill lists the bare names.
Select each one by its full name, as the deferred tool list shows it. The prefix depends on the
connector:

| Tools | Prefix |
| --- | --- |
| V2 connector | `mcp__claude_ai_Atlassian_MCP__` |
| V1 connector | `mcp__claude_ai_Atlassian__` |
| jira-workflow tools | `mcp__jira-workflow__` |

On V1, select the V1 names from [Operations that differ](#operations-that-differ). V1 has no
`executeRead` or `executeWrite`. Codex loads its tools without
this step, so skip it there.

In the same message as the `ToolSearch` call, read the cloud ID from the cache. Run the command
alone, with no pipe and no `$(...)`:

```bash
bash "${JW_ROOT}/scripts/jw-cache.sh" cloud-id get
```

On exit 1, call `getAccessibleAtlassianResources` once. When it returns more than one site, ask the
user which site the repo uses. Record the `id` with `jw-cache.sh cloud-id put <id>`. Pass the ID as
`cloudId` on every Jira call. Never call `getAccessibleAtlassianResources` when the cache has the ID.

A `transitionJiraIssue` call returns the issue after the transition. Take the new status from that
reply. Do not read the issue again to confirm it.

## `issue_brief`

Call `issue_brief` with the issue key. Each call reads Jira and replaces the saved reply for that key.
The tool does not cache briefs. To include the last three comments, pass `include: ["comments"]`.
The `Status category:` line gives the category key. The `Hierarchy level:` line gives the numeric level.
Either line can say `not set`.

Points and sprint have three states. A value gives the estimate or sprint membership.
`Points: no points field in this project` means the project has no points field. `Points: not set` and `Sprint: none` mean an empty value.
`not fetched (role not cached; run jira-setup)` means the tool could not request the role.
The final `Raw:` line names the saved reply. Pass the path to a script.

Only `jira-start` and `jira-quality` request all fields for DoR discovery.
When `jw-dor.sh fields <project>` prints `["*all"]`, fetch all fields once and check the saved reply.
See "Running the DoR Check" in `references/conventions.md`.

## Operations that differ

Most operations keep their name and their arguments. These do not.

| The skills say | V2 | V1 |
| --- | --- | --- |
| `listJiraIssueTransitions` | `executeRead` operation | `getTransitionsForJiraIssue` |
| `listJiraIssueLinkTypes` | `executeRead` operation | `getIssueLinkTypes` |
| `createJiraIssueLink` | `executeWrite` operation | `createIssueLink` |
| `addOrEditJiraIssueComment` | tool, with `commentBody` | `addCommentToJiraIssue` |
| `listJiraProjectIssueTypesMetadata` | `executeRead` operation | `getJiraProjectIssueTypesMetadata` |
| `lookupJiraAccountId` | `executeRead` operation | tool |
| `getJiraIssueTypeMetaWithFields` | `executeRead` operation | tool |

## Run an operation that is not a tool

The V2 connector offers a few operations as tools. It offers the rest through three runners.
`executeRead` runs reads. `executeWrite` runs writes that are not destructive.
`executeDestructive` runs deletes and changes that cannot be undone.

```json
{ "name": "listJiraIssueTransitions", "cloudId": "<cloud id>", "inputs": { "issueIdOrKey": "DEMO-12" } }
```

`cloudId` sits beside `name`, and never inside `inputs`. When you do not know the input
names of an operation, call `discover` with the goal. It returns the exact `name` and
`inputs`. Never guess an operation name.

## Arguments that differ

- **`createJiraIssue`:** V2 names the type `issueType`. V1 names it `issueTypeName`.
- **`transitionJiraIssue`:** V2 takes the transition as a string, `transitionId` or `transitionName`.
  V1 takes `transition: {"id": "..."}`. V2 rejects the V1 shape with "transition, targetStatus,
  sprint and board not supported yet". V2 may drop a comment passed in `update`: use
  `addOrEditJiraIssueComment`.
- **`getJiraIssue`:** V2 reads `fields` as field IDs. Pass `fieldsByKeys: true` when `fields`
  names system fields such as `summary`. The V2 reply holds the issue under `issues.nodes[0]`.
  The V1 reply holds the issue at the top level.
- **A custom field:** V2 returns it only when `fields` names it, or when `view` is `evidence`
  or `full`, and it does not appear as `fields.customfield_<id>`. See "Custom fields".
- **A search:** both connectors take `nextPageToken` and return `pageInfo.endCursor`.
  `maxResults` is at most 100 on V2. A count needs `searchResultMode: "count"`.
- **Rich text:** V2 returns and takes markdown unless `contentFormat` or
  `responseContentFormat` says `html`.

## Custom fields

The V1 connector put a custom field at `fields.customfield_10048`. The V2 connector files it
under `fields.customFields`, keyed by the label of the field, and the ID moves inside:

```json
"customFields": {
  "Story Points": { "id": "customfield_10048", "value": 1 },
  "Sprint": { "id": "customfield_10020", "value": [{ "id": 18534, "name": "Week 46", "state": "active", "boardId": 1811 }] }
}
```

A request that names a field by its ID gets the same shape, with or without `fieldsByKeys`.
The V2 connector also omits a requested field that has no value, so an issue with no points
has no points entry at all. An unset field and a field that nobody requested look alike.

- **Read a field by its ID:** find the entry of `customFields` whose `id` is the cached field
  ID, and read its `value`.
- **Find a field ID:** match the shape of the value, as the sprint recipe does, and take the ID
  from the `id` of the entry. The label is the key, and it is not the ID.
- **`jw-dor.sh`:** the script lifts each entry to `fields.<id>`. Pass `--omitted-is-unset` on
  V2, so that a points or epic field that the issue lacks is a gap and not "not evaluable".
- **Write a field:** `editJiraIssue` takes the ID as the key of `fields` on both connectors,
  for example `{ "customfield_10048": 3 }`.

## Hierarchy levels

The V2 type listing, `listJiraProjectIssueTypesMetadata`, has no `hierarchyLevel`. An issue
carries the level of its type in `issuetype.hierarchyLevel`, on both connectors. To get the
level of every type of a project, use the `issue_types` tool of the jira-workflow mod. It
reads one issue of each type, and it says `hierarchy level unknown` for a type with no issue.
A sub-task is always level -1.

Without the mod, search one issue of each type and read its level:

```text
project = "DEMO" AND issuetype = "Epic" ORDER BY key ASC
```

with `maxResults: 1` and `fields: ["issuetype"]`.

## Sprints and boards

The skills read the sprint off an issue, and they write it with `editJiraIssue`. V1 had no
board or sprint operation, and no operation took a REST path. V2 has board and sprint
operations, such as `listJiraBoardSprints` and `manageJiraSprint`, and the skills do not use
them yet. They move one issue for each call.
