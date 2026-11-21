# Design: the `issue_brief` mod tool

Status: draft for owner review. Nothing is built.

## Intent

A Jira issue read puts 23 to 35 KB of JSON into the model context. A seven-day review of
example-app sessions found that the same key was read up to six times in one session. About
440 KB of Jira reads sat in four long sessions, and each later turn re-read every byte at the cache
price. Those four sessions cost about 85% of the week's spend.

`issue_brief` returns the facts that a skill needs from one issue in about 2 KB, and it saves the raw
reply to disk. The model reads the brief. A script reads the raw file.

## Goals

- One call returns the brief of one issue: key, type, summary, status, priority, assignee, parent,
  labels, points, sprint, due date, links, subtasks, and the description.
- A typical brief is under 3 KB.
- The raw reply is saved as a file, and the brief names the path. `jw-dor.sh` and other scripts read
  that file, so no skill needs the raw JSON in context.
- The tool is always live. It never serves a stale status.

## Non-goals

- No write to Jira.
- No cache across calls in this release. A session that moves an issue to Done must not read a cached
  "In Progress". The saving comes from the size of the result, not from skipping the call. Six
  fetches at 2 KB cost 12 KB, where six fetches at 35 KB cost 210 KB.
- No ranking or judgment. The tool prints the text and the fields of the issue. ADR 0004 applies.
- No change to `jw-dor.sh`. It keeps its input contract.

## Anti-goals

- A brief that hides a field that a gate needs. `conventions.md` documents the failure: an absent
  field reads as a gap, and the gate reports a false FAIL on a complete issue. The brief therefore
  separates three states for every field. A value is a value. `not set` means Jira returned the
  field with no value. `not fetched` means the tool could not read the field, and it says why.
- A guess at a custom field. When the points or sprint field is not in the cache, the brief says
  `points: not fetched (role not cached; run jira-setup)`. It does not match a field by name.

## Constraints

- A hook has 10 seconds, and a call gets a 6 second pace (`TOOL_PACE_MS`). One brief makes two reads
  and a few script calls, which fits when each read takes about a second.
- Both Atlassian connectors must work. `hooks/lib/jira.ts` already falls from V2 to V1. The V2
  connector files custom fields under `fields.customFields` by label, and omits a field with no
  value. A V2 `getJiraIssue` that names `fields` needs `fieldsByKeys: true`, which `translate` adds.
- The tool needs the cached field roles. The points field depends on the issue type, and only the
  issue supplies its type. The tool therefore reads twice, as "Fetch twice" in `conventions.md`
  describes. The first read gets the built-ins. The second read gets the custom fields that
  `jw-resolve.sh` resolves for that project and type.

## Approaches

1. **Trim in the mod, two reads (recommended).** The tool reads the issue. It resolves the custom
   field ids from the cache with `jw-resolve.sh`, reads again for those fields, and saves the raw
   replies. Then it prints the brief. It reuses `liveIssue`, `jira`, `runScript`, and `jw-sections.sh`.
   Trade-off: two connector round trips per brief, and a dependency on a warm field cache.
2. **One read with `fields: ["*all"]`, trim in the mod.** One round trip, and no ordering problem.
   The reply is large, but the mod absorbs it and the model never sees it.
   Trade-off: the tool must find the points and sprint fields in an `*all` reply without the cache.
   That needs name matching, which breaks the anti-goal above. It also reads a large payload on every
   call.
3. **Serve from the mirror.** `chain_context` already reads the mirror. The mirror holds no points,
   sprint, links, assignee, or priority, so it cannot answer the questions of `jira-start` or
   `jira-work`. It also goes stale between syncs. This approach fails the "always live" goal.

My pick, and the reason: approach 1. It keeps the existing cache contract, it never guesses, and
the extra round trip costs less than one avoided large read.

## Design

**Tool.** `issue_brief`, registered in `register.ts` beside `chain_context`, in `hooks/lib/brief.ts`
with a test file `brief.test.ts`.

**Input.**

| Field | Type | Meaning |
| ----- | ---- | ------- |
| `key` | string, required | The issue key, such as `DEMO-12`. |
| `include` | string array, optional | Extra blocks: `comments` (the last 3, each cut at 500 characters), `subtasks`. `links` and `description` are always on. |
| `description` | `cut`, `full`, or `none` | Default `cut`: the first 1,500 characters. |

**Output.** One text block. The first line carries the key, type, summary, and status. The blocks
follow in a fixed order, so a model reads them the same way each time. The last lines are
`Acceptance criteria:` (from `jw-sections.sh`, or `not in the description`) and
`Raw: <path>` for the saved reply.

**Raw file.** The tool saves each reply with `$.fs.write`, as `review_fetch` does for its pages. The
path sits in the job temp directory. Skills pass it to `jw-dor.sh` in place of a pasted response.

**Skills.** `jira-start`, `jira-quality`, `jira-work`, `jira-done`, and `jira-sprint` replace their
`getJiraIssue` steps with `issue_brief`. A step that needs the raw shape reads the `Raw:` file.
`references/atlassian-connector.md` and `conventions.md` gain a short section for the tool.

**Failure.** A connector failure returns an `isError` result with its reason, as `serve` does today.
A failed second read leaves the first read's fields in the brief and marks the custom fields
`not fetched`, with the reason.

## Left to the builder

- The exact layout of the brief text, within the 3 KB goal.
- How links print, for example `blocks DEMO-9 "summary" [Done]`.
- Whether `jw-dor.sh` can take the saved file directly or needs a small `jq` step first.
- Test fixtures for both dialects. `connector-world.ts` and `jira-world.ts` already fake them.
- A version bump of `jira-workflow`, as the repo rules require.

## Open questions for the owner

1. **Comments.** I made them opt-in (last 3). Do the skills need them by default?
2. **Caching.** I left it out of this release for staleness safety. Say so if you want a short
   in-session cache, and I will add one with a clear invalidation rule.
3. **Guard.** A later release could warn when a skill calls `getJiraIssue` with `view: full` or
   `fields: ["*all"]`. I did not scope it here.
