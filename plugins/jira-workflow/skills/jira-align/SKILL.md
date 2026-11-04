---
name: jira-align
description: >
  This skill should be used when the user asks to "align my tickets", "which
  tickets have no parent", "does PROJ-XXXX fit its Epic", "what is out of scope
  for this Program", "what should I link this orphan to", "check my backlog
  against the Programs", "run the hierarchy alignment check", or "which of my
  issues sit under a Done Project". Use it for any question about how open work
  ties to the Epics, Projects, Programs, and Strategic Initiatives above it.
version: 0.1.0
argument-hint: "[PROJ-KEY] [--epic PROJ-KEY] [--mine] [--candidates]"
allowed-tools: ["Bash", "Read"]
---

# Jira Align

Check how open work ties to the Epics, Projects, Programs, and Strategic
Initiatives above it. A script does the arithmetic: verdicts, flags, and order.
This skill fetches the data, runs the script, judges fit within strict limits,
prints one report, and offers Jira writes that the user confirms.

## Invocation

```
/jira-workflow:jira-align
/jira-workflow:jira-align PROJ-1234
/jira-workflow:jira-align --epic PROJ-120
/jira-workflow:jira-align --mine
/jira-workflow:jira-align --candidates
```

Arguments:

- `PROJ-1234`: one issue.
- `--epic PROJ-120`: the open children of that Epic.
- `--mine`: the open issues assigned to the user.
- `--candidates`: the sprint candidates, which are the issues in Backlog with no sprint.
- None of these: both queues, `--mine` and `--candidates` together.

## Rules that never bend

The report is the shared answer. Judgment is advice that differs between runs.
These rules keep the advice from hiding work.

1. The report holds every issue in the pile exactly once. Never drop one.
2. An issue with a hard signal prints before every issue without one. Print in
   the script's `order`. Never sort again.
3. A `conflict` needs one quoted out-of-scope line that plainly covers the
   issue, and the container's key. A `weak fit` needs one quoted purpose or
   scope line, and the container's key. Without both, the answer is `can't tell`.
4. Silence in a card never lowers an issue's place. A missing section is a card
   gap and nothing more.
5. Every judgment carries its quote, its source key, and the label "(model
   judgment, may differ per run)".
6. A flag adds information. It never removes an issue from a list.
7. A judgment never changes a verdict or an `order`.
8. The skill reads descriptions and fields. It reads no comment.
9. A Jira write needs the user's yes to the exact draft.

## Workflow

Steps 1 to 6 only read. Step 7 writes, and only after a yes.

### Step 1 — Choose the pile

Resolve the project. `resolve-project` returns the key's project, or
`default_project` when no key is given. It exits 2 when the project is not in
`jira_projects`. The skill works on one project per run.

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-config.sh" resolve-project [PROJ-KEY]
today=$(date +%Y-%m-%d)
```

Take `today` once. Pass it to every `check` run, so a run that crosses midnight
cannot split its reports.

Every Jira call here takes the site's `cloudId`. Read it with
`jw-cache.sh cloud-id get`. On exit 1, call `getAccessibleAtlassianResources` and
record the site's `id` with `jw-cache.sh cloud-id put <id>`.

Build one condition for the pile:

- Assigned: `assignee = currentUser() AND statusCategory != Done`
- Candidates: `status = Backlog AND sprint is EMPTY`
- Epic children: `parent = {EPIC} AND statusCategory != Done`
- One issue: `key = {KEY}`

The default pile joins Assigned and Candidates with `OR`. Run one query for the
pile, not one per queue, so an issue that sits in both arrives once.

```jql
project = {project} AND ({condition}) ORDER BY updated DESC
```

Before any fetch, count the pile. Call `searchJiraIssuesUsingJql` with
`searchResultMode: "count"` and the same condition. A pile above 300 issues is
too large for one run. Say so, name the count, and ask for `--epic` or
`--mine`. Fetch nothing. Keep the count as `total` for Step 4.

### Step 2 — Check the types

Call `getJiraProjectIssueTypesMetadata` with `cloudId`, `projectIdOrKey`, and
`maxResults: 200`. Compare the `hierarchyLevel` of each type with the Epic
type's. When no type sits above the Epic type, say that the project defines no
issue type above Epic, so alignment has no target. Stop. State no number.

Pass the response to the script as `types`, unchanged.

### Step 3 — Fetch the pile and the ancestors

Fetch the pile with `searchJiraIssuesUsingJql`. Name the fields, because the
default set holds no `parent`, `duedate`, or `issuelinks`: `summary`, `status`,
`issuetype`, `priority`, `labels`, `parent`, `duedate`, and `issuelinks`. Use
`maxResults: 100` and follow `nextPageToken` until it ends. The script reads no
description from the pile, so fetch none.

Then fetch the ancestors, one level at a time:

1. Collect the parent keys of the pile that belong to the same project.
2. Query them with `key in (...)`, at most 50 keys a query. Name the fields
   `summary`, `status`, `issuetype`, `priority`, `parent`, `duedate`,
   `description`, and `updated`. Set `responseContentFormat: "markdown"`.
3. Collect the parent keys of what came back. Repeat until no new key appears.

Never follow a parent in another project. Its nested `parent` object is the
whole record, and the script ends the chain there.

### Step 4 — Run the script

Re-type each issue into the shape under "The projection". Cut the pile into
chunks of at most 75 issues. Every chunk gets the same `ancestors`, the same
`types`, and the same `--today`. Pipe each chunk to `check` and save the report:

```bash
dir=$(mktemp -d)
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-align.sh" check --today "$today" > "$dir/chunk-1.json" <<'JSON'
{"issues": [ ... ], "ancestors": [ ... ], "types": { ... }}
JSON
```

Always run `merge` over the saved reports, even for one chunk. Pass the counts
that Jira gave, so Jira counts and the model does not:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-align.sh" merge \
  --expect total=120 --expect no_parent=9 --expect priority:High=4 \
  "$dir"/chunk-*.json > "$dir/report.json"
```

The counts come from `searchResultMode: "count"` queries over the same pile
condition:

- `total`: the count from Step 1.
- `no_parent`: the same query plus `AND parent is EMPTY`.
- `priority:<name>`: the same query plus `AND priority = "<name>"`, once for each
  name in `jw-config.sh hierarchy`, under `hard_signals.priorities`.

A run for one issue passes no `--expect`.

The script exits with one of three codes:

- `0`: it printed the report. Read `meta.applies`. When it is `false`, say what
  Step 2 says and stop.
- `2`: the input or the settings are wrong. Print the message and stop. A retry
  cannot fix it.
- `3`: a retryable failure. Stdout holds `{"error": ...}`. After
  `missing_ancestors`, fetch the keys it names into `ancestors` and run again.
  After any other name, fetch the whole pile again, run `check` on every chunk,
  and run `merge` again. Retry once. A second failure stops the run. Print the
  error name.

The full contract is in `$CLAUDE_PLUGIN_ROOT/references/helper-scripts.md`, under
`jw-align.sh`.

### Step 5 — Judge

Filled in by a later task.

### Step 6 — Print the report

Filled in by a later task.

### Step 7 — Offer the write

Filled in by a later task.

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
  other label. Step 7 reads the full labels again from Jira.
- `issuelinks` holds every link that has an `outwardIssue`, in the form above.
  The script filters them by phrase.
- A parent in the same project is `{"key": ...}`. A parent in another project
  is the nested form above.
- Copy each `description` verbatim, in markdown. Never trim or summarize it.
- Every container parent goes in `ancestors`, even when the pile holds it too.
  The parent of a Sub-task goes in as well, so no chunk needs a retry.

## Common Rationalizations

Filled in by a later task.

## Reference Files

- **`$CLAUDE_PLUGIN_ROOT/references/helper-scripts.md`** — the `jw-align.sh`
  contract, the input shapes, and the exit codes
- **`$CLAUDE_PLUGIN_ROOT/references/hierarchy.md`** — the heading aliases that
  fill each card section, and the type definitions
