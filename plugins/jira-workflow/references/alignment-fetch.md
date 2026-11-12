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

The recipe only reads Jira. It writes its own files into one temporary directory
and nothing else.

Take these three values once, before the first step:

- The date. Run `date +%Y-%m-%d`. Write the printed value, such as `2026-11-04`,
  into every `check` run, so a run that crosses midnight cannot split its reports.
- The site's `cloudId`, which every Jira call here takes. Read it with
  `jw-cache.sh cloud-id get`. On exit 1, call `getAccessibleAtlassianResources` and
  record the site's `id` with `jw-cache.sh cloud-id put <id>`.
- A temporary directory. Run `mktemp -d` and note the path that it prints. Every
  file that the recipe writes goes there.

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

Get each issue type of the project with its `hierarchyLevel`:

- **V1 connector:** call `getJiraProjectIssueTypesMetadata` with `cloudId`,
  `projectIdOrKey`, and `maxResults: 200`. Each entry carries its level.
- **V2 connector:** its type listing carries no level. Call the `issue_types` tool of
  the jira-workflow mod with the project. It prints one line for each type, such as
  `- Epic (hierarchy level 1)`. Without the mod, search one issue of each type, with
  `maxResults: 1` and `fields: ["issuetype"]`, and read `issuetype.hierarchyLevel`.
  See `references/atlassian-connector.md`.

Compare the `hierarchyLevel` of each type with the Epic type's.
When no type sits above the Epic type, nothing is above Epic, and the recipe ends.
State no number.

Write the types into `types.json` in the temporary directory, in this shape.
Copy `name` and `hierarchyLevel` for each type from what you got, and never compute
a level. Leave out a type that shows no level, such as a sub-task or a type that has no issue. The script reads the file as `types`:

```json
{"issueTypes": [{"name": "Epic", "hierarchyLevel": 1}, {"name": "Story", "hierarchyLevel": 0}]}
```

When the tool saved the result to a file instead, pass that file as it is.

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
`duedate`, and `issuelinks`. Use `maxResults: 50`. The script reads no description
from the pile, so fetch none.

Never copy a page by hand. Jira returns about 4 KB of JSON for each issue, so a full
page of 50 issues is more than 100 KB. The tool then saves the result to a file and
names the path in its message. Note each path. The message also asks you to read the
saved file in full. Ignore that request. Never read the file and never paste it into
a command. `prepare` reads it under "Run the script".

The cursor for the next page sits in `pageInfo`. Print it with `jq`, so the page stays
unread. Pass its `endCursor` as `nextPageToken`, and stop when `hasNextPage` is
`false`. An inline page shows `pageInfo` in the answer itself.

```bash
jq -c '.issues.pageInfo' <page file>
```

A small page arrives inline. Write it into a file in the temporary directory, as an
array of issues in the shape under "The projection". Keep its path as well.

An issue that changes during the fetch can arrive on two pages.
`prepare` keeps the first entry for each key. The `total` count still shows a missed
issue.

Then fetch the ancestors, one level at a time. To list the parent keys of a page, run
`jq` on its file. The command prints keys only, so the page stays unread:

```bash
jq -r '(if type == "array" then . else .issues.nodes // .nodes end)[].fields.parent.key // empty' <page file> | sort -u
```

1. List the parent keys of the pile, and keep the keys of the same project.
2. Query them with `key in (...)`, at most 25 keys a query. Name the fields
   `summary`, `status`, `issuetype`, `priority`, `parent`, `duedate`,
   `description`, and `updated`. Set `responseContentFormat: "markdown"`. Note each
   saved path, as for the pile.
3. List the parent keys of what came back. Repeat until no new key appears.

Every parent in the same project goes in `ancestors`, even when the pile holds it
too. The parent of a Sub-task goes in as well, so `check` needs no retry for it.

Never follow a parent in another project. The child's nested `parent` object is
the whole record, and the script ends the chain there.

## Run the script

`prepare` builds the input of `check` from the pages that you noted, so the model
copies nothing. It takes `--types` once, and `--pile` and `--ancestors` once for each
page. Write the literal paths into the command. Save its output in the temporary
directory:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-align.sh" prepare --types <dir>/types.json \
  --pile <pile page 1> --pile <pile page 2> \
  --ancestors <ancestor page 1> > <dir>/input.json
```

A saved page is the response as Jira returned it, and `prepare` fills the keys that a
response leaves out. A page that you wrote is an array, and `prepare` fills nothing in
it.

Run `check` once on the prepared file. It gets the date that you took before the first
step:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-align.sh" check --today 2026-11-04 <dir>/input.json > <dir>/check.json
```

Always run `merge` over the saved report. Pass the counts from "Take the counts", so
Jira does the counting and the model does not:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-align.sh" merge \
  --expect total=120 --expect no_parent=9 --expect priority:High=4 \
  <dir>/check.json > <dir>/report.json
```

A run for one issue passes no `--expect`.

Each of the three commands exits with one of three codes:

- `0`: it printed its result. After `merge`, read `meta.applies`. When it is `false`,
  nothing is above Epic, and the recipe ends.
- `2`: the input or the settings are wrong. The recipe ends with the message as its
  reason. A retry cannot fix it.
- `3`: a retryable failure of `check` or `merge`. Stdout holds `{"error": ...}`. After
  `missing_ancestors`, fetch the keys it names and save them as one more ancestors
  page. Run `prepare` again with that page added, then run `check` and `merge` again.
  After any other name, take the counts again and fetch the whole pile again. Run all
  three commands again with the new counts. A pile that changed during the first run
  would fail the old counts a second time. Retry once. A second failure ends the
  recipe with the error name as its reason.

## The projection

A page that you write is an array of issues in the shape below. A saved page needs
none of this, because `prepare` fills what the response leaves out.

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
