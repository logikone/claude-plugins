# Alignment fetch

This recipe fetches a pile of issues and their ancestors, runs `jw-align.sh`, and
produces one merged report. `jira-align` and every skill that shows alignment
follow it, so it lives here once. The script contract is in
`references/helper-scripts.md`, under `jw-align.sh`.

## Inputs and output

Inputs:

- A project key. `jw-config.sh resolve-project` gives it.
- A pile condition: a JQL condition on the issues of that project, such as
  `assignee = currentUser() AND statusCategory != Done`, or `key = PROJ-1234` for
  one issue.

Output: one merged report, saved as `report.json` in a temporary directory, as
`jw-align.sh merge` prints it.

The recipe only reads Jira. It writes the report files into one temporary
directory and nothing else.

Take these two values once, before the first step:

- The date. Run `date +%Y-%m-%d`. Write the printed value, such as `2026-11-04`,
  into every `check` run, so a run that crosses midnight cannot split its reports.
- The site's `cloudId`, which every Jira call here takes. Read it with
  `jw-cache.sh cloud-id get`. On exit 1, call `getAccessibleAtlassianResources` and
  record the site's `id` with `jw-cache.sh cloud-id put <id>`.

Shell state does not persist between Bash calls, so a variable that one call sets
is empty in the next. Write each value into every command that needs it.

The recipe can end early. Each case below hands one reason to the caller:

- No issue type sits above the Epic type.
- The pile holds more than 300 issues.
- A step fails: a Jira error, a missing connection, a script exit 2, or a second
  exit 3.

`jira-align` stops and says why. Every other skill prints "Alignment check
skipped: <reason>" and carries on with its own job, except when no type sits above
the Epic type. Then the skill says nothing about alignment.

## Check the types

Call `getJiraProjectIssueTypesMetadata` with `cloudId`, `projectIdOrKey`, and
`maxResults: 200`. Compare the `hierarchyLevel` of each type with the Epic type's.
When no type sits above the Epic type, nothing is above Epic, and the recipe ends.
State no number.

Pass the response to the script as `types`, unchanged.

## Take the counts

Before any fetch, count the pile. Call `searchJiraIssuesUsingJql` with
`searchResultMode: "count"` and the pile query from the next section, without its
`ORDER BY`. Take every count now, so that the counts and the fetch see the same
pile:

- `total`: the pile condition alone.
- `no_parent`: the same query plus `AND parent is EMPTY`.
- `priority:<name>`: the same query plus `AND priority = "<name>"`, once for each
  name in `jw-config.sh hierarchy`, under `hard_signals.priorities`.

A pile above 300 issues is too large for one run. The recipe ends here, and it
fetches nothing. A run for one issue takes no counts.

## Fetch the pile and the ancestors

Fetch the pile with `searchJiraIssuesUsingJql`, even when the caller holds the same
issues from its own search. The caller's fields may leave out `labels`, `duedate`,
or `issuelinks`, and the script requires them. Run one query:

```jql
project = {project} AND ({condition}) ORDER BY updated DESC
```

Name the fields, because the default set holds no `parent`, `duedate`, or
`issuelinks`: `summary`, `status`, `issuetype`, `priority`, `labels`, `parent`,
`duedate`, and `issuelinks`. Use `maxResults: 100` and follow `nextPageToken` until
it ends. The script reads no description from the pile, so fetch none. An issue
that changes during the fetch can arrive on two pages, and the script stops on a
duplicate key.
Keep one entry for each key before you cut chunks. The `total` count still shows
a missed issue.

Then fetch the ancestors, one level at a time:

1. Collect the parent keys of the pile that belong to the same project.
2. Query them with `key in (...)`, at most 50 keys a query. Name the fields
   `summary`, `status`, `issuetype`, `priority`, `parent`, `duedate`,
   `description`, and `updated`. Set `responseContentFormat: "markdown"`.
3. Collect the parent keys of what came back. Repeat until no new key appears.

Never follow a parent in another project. The child's nested `parent` object is
the whole record, and the script ends the chain there.

## Run the script

Re-type each issue into the shape under "The projection". Cut the pile into
chunks of at most 75 issues. Every chunk gets the same `ancestors`, the same
`types`, and the same `--today`. Make one directory for the reports, and note
the path that it prints:

```bash
mktemp -d
```

Pipe each chunk to `check` and save the report in that directory. Write the
literal path into every command:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-align.sh" check --today 2026-11-04 > <dir>/chunk-1.json <<'JSON'
{"issues": [ ... ], "ancestors": [ ... ], "types": { ... }}
JSON
```

Always run `merge` over the saved reports, even for one chunk. Pass the counts
from "Take the counts", so Jira does the counting and the model does not:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-align.sh" merge \
  --expect total=120 --expect no_parent=9 --expect priority:High=4 \
  <dir>/chunk-*.json > <dir>/report.json
```

A run for one issue passes no `--expect`.

The script exits with one of three codes:

- `0`: it printed the report. Read `meta.applies`. When it is `false`, nothing is
  above Epic, and the recipe ends.
- `2`: the input or the settings are wrong. The recipe ends with the message as its
  reason. A retry cannot fix it.
- `3`: a retryable failure. Stdout holds `{"error": ...}`. After
  `missing_ancestors`, fetch the keys it names into `ancestors` and run again.
  After any other name, take the counts again and fetch the whole pile again.
  Run `check` on every chunk, then run `merge` again with the new counts. A pile that
  changed during the first run would fail the old counts a second time. Retry
  once. A second failure ends the recipe with the error name as its reason.

## The projection

The script requires every key below. Write each one, with `null` where Jira
returns nothing, and `[]` for `labels` and `issuelinks`. Jira Cloud leaves out
`parent` when an issue has none, so write `"parent": null` yourself. A missing
key stops the run with exit 2.

A pile issue:

```json
{"key": "PROJ-231", "fields": {
  "summary": "Add dark mode to the admin console",
  "status": {"statusCategory": {"key": "indeterminate"}},
  "issuetype": {"name": "Story", "hierarchyLevel": 0},
  "priority": {"name": "High"},
  "labels": ["fit-ok-PROJ-120"],
  "parent": {"key": "PROJ-120"},
  "duedate": null,
  "issuelinks": [
    {"type": {"outward": "blocks"},
     "outwardIssue": {"key": "PROJ-240",
       "fields": {"status": {"statusCategory": {"key": "new"}}}}}
  ]
}}
```

An ancestor:

```json
{"key": "PROJ-120", "fields": {
  "summary": "Admin console polish",
  "status": {"statusCategory": {"key": "indeterminate"}},
  "issuetype": {"name": "Epic", "hierarchyLevel": 1},
  "priority": {"name": "Medium"},
  "parent": {"key": "PROJ-60"},
  "duedate": "2026-12-15",
  "description": "## Purpose\nImprove the admin console for daily operators.",
  "updated": "2026-11-01T09:30:00.000+0000"
}}
```

A parent in another project, nested in the child's `parent`:

```json
"parent": {"key": "OTHER-9", "fields": {
  "issuetype": {"name": "Project", "hierarchyLevel": 2},
  "status": {"statusCategory": {"key": "indeterminate"}},
  "priority": {"name": "High"}
}}
```

Re-typing rules:

- Copy `hierarchyLevel` from Jira. Never compute it.
- `status` is `{"statusCategory": {"key": ...}}`, with the category key Jira
  returns: `new`, `indeterminate`, or `done`.
- `priority` is `{"name": ...}`, or `null` when Jira returns none.
- `labels` holds only the labels that start with `fit-ok-`. The script reads no
  other label. A caller that writes a label must read the full labels again from
  Jira.
- `issuelinks` holds every link that has an `outwardIssue`, in the form above.
  The script filters them by phrase.
- A parent in the same project is `{"key": ...}`. A parent in another project
  is the nested form above.
- Copy each `description` verbatim, in markdown. Never trim or summarize it.
- Every container parent goes in `ancestors`, even when the pile holds it too.
  The parent of a Sub-task goes in as well, so no chunk needs a retry.
