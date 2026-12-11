# Container triage

## Save the Jira data

1. Follow [Alignment fetch](alignment-fetch.md) for the site ID, temporary directory, date, project types, and ancestor lookup.
   Keep the same date for both ranking passes. In each shell call, use the actual temporary paths and run helpers from the project checkout.
2. Save the project types in `types.json` with their Jira names and hierarchy levels.
   An Epic can have children even when the project has no higher type. Continue in that case.
3. Extract one `{key, fields}` object from the root's saved reply into `root.json`.
   Keep the summary, priority, parent, status, and issue type. The brief requests priority.
   If a fallback omitted priority, fetch the root with these fields.
   Follow its parent chain as in the alignment recipe. Save the ancestors above the root in `ancestors.json` as an array of `{key, fields}` objects.
   Use `[]` when the root has no ancestors in scope.

Use the existing connector and the [host response shapes](atlassian-connector.md).
Save each raw response before extracting fields. Keep a connector file by its path.
For an inline result, pass the tool result directly to the host's file writer in code.
You can also extract a saved tool result by its call ID.
Never copy a page by hand, paste its text into a command, or reconstruct it from chat.
Stop if the host cannot save the complete result.

## Fetch one level at a time

Start with the root key as the only parent. Each level uses one bounded JQL query across all current parents.

```jql
parent in (<parent keys>) ORDER BY Rank ASC, key ASC
```

1. Count the same condition without `ORDER BY`. Use `searchJiraIssuesUsingJql` with `searchResultMode: "count"`.
   A zero count ends the walk. Keep all statuses. Done issues can resolve blockers, and a Done container can have open descendants.
2. Allow up to four child levels and 500 descendants in total. The root and its ancestors do not count.
   If the next level exceeds either cap, stop before fetching it. Name the affected parents, the cap, and the server count for the omitted level.
   Deeper counts are unknown. Return no partial ranking.
3. Fetch the counted query with `maxResults: 50`. Request `summary`, `status`, `issuetype`, `priority`, `parent`, `duedate`, `issuelinks`, and `assignee`.
   Request the full view where the connector requires it. Keep both directions of each issue link and the status category.
4. Save the pages in cursor order. On Claude, follow `pageInfo.endCursor` while `hasNextPage` is true.
   On Codex, unwrap `data` and follow `nextPageToken` until the last page. Stop on a missing required cursor or a repeated cursor.
   Stop with exit 2 if a nonfinal page is empty or the rows exceed the server count.
5. Use jq to join the saved rows in page order. Compare both the row count and the distinct key count with the server count.
   On a mismatch, stop with exit 2. Report the level, server count, row count, and distinct key count. Discard the partial result.
6. Use each child's `issuetype.hierarchyLevel`, or look up its type name in the saved types.
   Stop at level 0 for that branch. Use only children above level 0 as parents of the next query.
   Stop on an unresolved level. Continue until no parent remains.

For example, run this check on the decoded search bodies for one level.
Replace `<count>` with its server count and list the page files in fetch order.

```bash
jq -es --argjson count <count> '
  map(.issues | if type == "array" then . else .nodes end
      | if type == "array" then . else error("missing issue rows") end)
  | (add // []) as $rows
  | ($rows | length) as $total | ($rows | unique_by(.key) | length) as $distinct
  | if $total == $count and $distinct == $count then $rows
    else error("expected \($count) children, got \($total) rows and \($distinct) keys") end
' <page-files> > <dir>/level-1.json || exit 2
```

Join the verified level arrays in walk order. For an empty walk, use an empty array.
Keep the root's actual priority on each direct child's parent so the ranker can resolve inheritance.
The example uses two levels. Supply the actual level files, or `/dev/null` for an empty walk.

```bash
jq -s --slurpfile root <dir>/root.json --slurpfile ancestors <dir>/ancestors.json \
  --slurpfile types <dir>/types.json '
  $root[0] as $r | {root: $r.key, ancestors: $ancestors[0], types: $types[0],
    issues: [(add // [])[] | if .fields.parent.key == $r.key
             then .fields.parent.fields.priority = $r.fields.priority else . end]}
' <dir>/level-1.json <dir>/level-2.json > <dir>/input.json
```

## Check the top candidates

1. Rank once without DoR results. Take only the keys in the first `.groups.start_now`.

   ```bash
   bash "${JW_ROOT}/scripts/jw-rank.sh" check --today <date> <dir>/input.json > <dir>/first.json
   jq -r '.groups.start_now[].key' <dir>/first.json
   ```

2. For each candidate, follow Step 1 of `jira-start`. Use the `Raw:` path from `issue_brief` for the saved reply.
   For discovery or fallback, use the path of the saved reply from that request.
   Select the flags as in Step 2 of `jira-start`. Save each candidate's report in its own file.

   ```bash
   bash "${JW_ROOT}/scripts/jw-dor.sh" check <flags> <saved-reply-path> > <dir>/candidate-dor.json
   ```

   On exit 3, fetch all fields once and save the reply as in Step 1 of `jira-start`.
   Select the flags for this saved reply. Rerun the check with `--fetched all`.
   Stop on an error or a second incomplete report.
3. Build `dor.json` from the final candidate reports. A FAIL names the first failing criterion in script order.
   A complete report with no FAIL maps to `pass`. Use `{}` when the first pass has no candidates.

   ```bash
   jq -s 'map({key: .issue_key, value:
     (first(.gaps[] | select(.severity == "FAIL") | "fail:" + .criterion) // "pass")})
     | from_entries' <candidate-report-files> > <dir>/dor.json
   ```

4. Rank the same input again with the saved map and date. On an error, stop and show the reason.
   A leaf that enters Start now on this pass can have `dor: "unchecked"`. Show that value.

   ```bash
   bash "${JW_ROOT}/scripts/jw-rank.sh" check --dor <dir>/dor.json --today <date> <dir>/input.json > <dir>/report.json
   ```

## Show the report

Use the final script output for every count, cap, rank, flag, and group. Keep its row order.
Show the root key and summary with `meta.counts.epics` and `meta.counts.open_leaves`.
When the first child count was zero, print “No child issues” and return to the transition offer.
An empty leaf group alone does not mean the container has no children.

| Section | What to show |
| --- | --- |
| Epics, ranked | Each row of `epics`, including an Epic with no leaves. Show rank, key, summary, effective priority, ready count, blocked count, and the Epics it unblocks. |
| Start now | The caps from `meta.caps`. For each `groups.start_now` row, show its Epic, key, summary, effective priority, and DoR result. |
| Next wave | For `groups.next_wave`, show the keys in `after`. When `reason` is `cap`, say the leaf is ready and the Start now list is full. |
| Not ready | For `groups.not_ready`, show the key and script reason. Name the blockers, cycle, or failed DoR criterion. |
| In flight | For `groups.in_flight`, show the key, summary, and assignee, or “unassigned.” |

Keep each leaf under its reported Epic. Show its priority source and any `due soon` or `overdue` flags.
For a nonempty container, add one short observation after the groups. Label it “Advisory” and keep it in chat.
Return to the transition and leaf choices in `jira-start`.
