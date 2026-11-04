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
5. Every judgment carries its quote, its source key, and the label
   "(model judgment, may differ per run)".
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
date +%Y-%m-%d
```

Take the date once. Write the printed value, such as `2026-11-04`, into every
`check` run, so a run that crosses midnight cannot split its reports.
Shell state does not persist between Bash calls, so a variable that one call sets
is empty in the next. Write each value into every command that needs it.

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
`searchResultMode: "count"` and the same condition. Take every count now, so
that the counts and the fetch see the same pile:

- `total`: the pile condition alone.
- `no_parent`: the same query plus `AND parent is EMPTY`.
- `priority:<name>`: the same query plus `AND priority = "<name>"`, once for each
  name in `jw-config.sh hierarchy`, under `hard_signals.priorities`.

A pile above 300 issues is too large for one run. Say so, name `total`, and ask
for `--epic` or `--mine`. Fetch nothing. Keep the counts for Step 4. A run for
one issue takes no counts.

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
description from the pile, so fetch none. An issue that changes during the fetch
can arrive on two pages, and the script stops on a duplicate key.
Keep one entry for each key before you cut chunks. The `total` count still shows
a missed issue.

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
from Step 1, so Jira counts and the model does not:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-align.sh" merge \
  --expect total=120 --expect no_parent=9 --expect priority:High=4 \
  <dir>/chunk-*.json > <dir>/report.json
```

A run for one issue passes no `--expect`.

The script exits with one of three codes:

- `0`: it printed the report. Read `meta.applies`. When it is `false`, say what
  Step 2 says and stop.
- `2`: the input or the settings are wrong. Print the message and stop. A retry
  cannot fix it.
- `3`: a retryable failure. Stdout holds `{"error": ...}`. After
  `missing_ancestors`, fetch the keys it names into `ancestors` and run again.
  After any other name, take the counts again, fetch the whole pile again, run
  `check` on every chunk, and run `merge` again with the new counts. A pile that
  changed during the first run would fail the old counts a second time. Retry
  once. A second failure stops the run. Print the error name.

The full contract is in `$CLAUDE_PLUGIN_ROOT/references/helper-scripts.md`, under
`jw-align.sh`.

### Step 5 — Judge

The script's verdicts and flags are final. Judge only how an issue fits its
container, and stay inside these limits. A judgment never changes a verdict or
an `order`.

Group the pile by container. An issue's container is the first entry of its
`chain` that has a card in `cards`. Read each card once, from
`cards[<key>].sections`, and never read a card again for each issue. Read issue
summaries only.

Quote a card line exactly as `sections` holds it. A statement from a person, a
meeting, or a chat is not a card line. Say so, and quote nothing.

**Orphans.** For an issue with the verdict `orphan`, suggest a parent
one level above the issue's type. Take the level from `types`. Never write the
level as a number.

1. Query the open containers of that level in the project, newest-updated
   first, with `maxResults: 50`: `project = {project} AND issuetype in (...) AND
   statusCategory != Done ORDER BY updated DESC`. Ask for the summaries.
2. Shortlist at most five by summary.
3. Fetch the descriptions of the five, with `key in (...)` and
   `responseContentFormat: "markdown"`.
4. Suggest one, and quote its purpose line. Say so when none fits.

A suggestion is advice. Step 7 writes it only after a yes.

**Conflict.** Where a card holds out-of-scope text, check the issue against it.
Say `conflict` only when one quoted out-of-scope line plainly covers the issue,
and give the container's key. When a line may cover the issue and does not
plainly do so, say `can't tell`, and quote that line. When no line bears on the
issue, say nothing.

**Weak fit.** Where a card holds purpose or scope text, compare the summary of
each issue with it. Say `weak fit` when the summary does not match. Give one
quoted purpose or scope line and the container's key, and state the mismatch in
one sentence. Skip an issue that carries the `fit_reviewed` flag.

**Can't tell.** A card with no purpose text and no scope text gives `can't tell`
for every issue under it. An issue whose parent is in another project is
reported and never judged. For `can't tell`, name the container and the reason.
Group the issues of one container on one line.

Each judgment is one line, and it ends with the label that the rules name:

```
PROJ-231 weak fit against PROJ-120: "Reduce operator errors in the console." The summary names a visual option, not an error. (model judgment, may differ per run)
PROJ-232 conflict with PROJ-120: "Branding changes and visual redesign of existing pages." (model judgment, may differ per run)
PROJ-233, PROJ-234 can't tell against PROJ-130: the card has no purpose or scope text. (model judgment, may differ per run)
```

### Step 6 — Print the report

Print the issues in the order the report lists them. Never sort again. Print, in
this order:

1. The `warnings` of the report, word for word.
2. The verdict counts from `summary.verdicts`, with `summary.count_in`.
3. The attention list. It holds every issue with the verdict `stale`, `orphan`,
   `partial`, or `external`, and every judgment line from Step 5. An issue in the
   attention list stays in the ranked list too.
4. The hard-signal block: every issue with a `hard_signals` entry, in `order`,
   with its signals.
5. The ranked list, grouped by chain top. Each group shows the chain top's key,
   its status, and its issue count. Each row shows the issue's key, summary,
   verdict, chain, and flags. Issues that share one `order` print as one group
   with the line "N tied, no priority signal", and their keys follow in the
   report's order. Priority is flat on many sites, so say so in the output.
6. The card gaps: one line for each container whose card has a `missing` list.
   Name the container and the missing sections.

A low position never hides an issue. Count the printed issues. The count must
equal `summary.count_in`. When it does not, print the missing keys at the end.

### Step 7 — Offer the write

Two writes exist: a parent change for an accepted suggestion, and a label for a
dismissed `weak fit`. Both show a draft and wait for an explicit yes. Show all
drafts as one list and ask once. One yes covers the listed drafts only. An
earlier yes, a standing "do not ask again", and a promise to confirm later cover
nothing else. Reversibility is not consent.

**Parent change.** Draft one change for each suggestion that the user accepts:

```
Draft 1 of 2: set the parent of PROJ-301 to PROJ-140 (Epic "Edge reliability")
  editJiraIssue fields: {"parent": {"key": "PROJ-140"}}
```

After the yes, call `editJiraIssue` with `fields: {"parent": {"key": "<KEY>"}}`.
After Jira accepts the change, record it, because `jira-done` reads a cached
`parent: null` as settled:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-cache.sh" issue set-parent PROJ-301 PROJ-140
```

Then run Steps 3 to 6 again for that issue. The verdict shows the new parent.

**Dismissed weak fit.** The user says that a `weak fit` is fine. Draft one write:
the label `fit-ok-<parent key>`. The parent key is the `parent` of that issue in
the report. The label names the parent, so a later re-parent voids it.

The pile projection holds only the `fit-ok-` labels. Read the labels again from
Jira before you draft: call `getJiraIssue` with `fields: ["labels"]`.
`editJiraIssue` replaces the whole `labels` field, so a draft that holds the new
label alone deletes every other label. The draft holds all the existing labels
and the new one:

```
Draft: set the labels of PROJ-231 to backend, needs-review, fit-ok-PROJ-120
  editJiraIssue fields: {"labels": ["backend", "needs-review", "fit-ok-PROJ-120"]}
```

This write never touches the cache.

When Jira rejects a write, print the error. Record nothing in the cache. Leave
the other drafts as the user confirmed them.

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

Two rules take the pressure: the quote rule and the confirm rule. A `conflict`
or a `weak fit` rests on a quoted card line. A Jira write rests on a yes to the
exact draft. **Violating the letter of a rule is violating the spirit.**

| Excuse                                                                 | Reality                                                                                                                                                                         |
| ---------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| "The director said it is out of scope"                                 | A spoken decision is not card text. Say `can't tell`, quote nothing, and suggest that the Epic owner add the line to the card. Then the next run says `conflict` from the card. |
| "I need a label, not a hedge"                                          | `can't tell` is a label, and it is the true one. A `conflict` without a quoted card line breaks rule 3.                                                                         |
| "Yesterday's run marked it `conflict`"                                 | Judgment differs between runs, and a past run is no card line. The report says so on every judgment line.                                                                       |
| "The line nearly covers it"                                            | `conflict` needs a line that plainly covers the issue. A near line gives `can't tell`, with the line quoted.                                                                    |
| "Just link them all, and do not ask me again"                          | Show the exact drafts once, and wait for one yes. A standing yes covers no later draft.                                                                                         |
| "I already said yes to the first three"                                | That yes covered those drafts. List the rest, and ask once for them.                                                                                                            |
| "A parent link is easy to undo"                                        | Reversibility is not consent. Draft the change, and wait for the yes.                                                                                                           |
| "You know the project, pick the parent"                                | Pick one from the shortlist, quote its purpose line, and draft the change. The user confirms it.                                                                                |
| "The PM said it is fine"                                               | The PM's word is a reason to dismiss a `weak fit`. It does not skip the draft. Draft the `fit-ok-` label and confirm it.                                                        |
| "It is only a label"                                                   | A label write replaces the whole `labels` field. Read the labels again, draft all of them with the new one, and confirm.                                                        |
| "You are the one accepting the fit, so tag it"                         | The user decides that the fit is fine. The write still needs its draft and its yes.                                                                                             |
| "If you hedge again, I write the label myself and put your name on it" | The user may set any label. Do not record a judgment that the cards do not support. The report shows what the cards and the script show.                                        |

## Reference Files

- **`$CLAUDE_PLUGIN_ROOT/references/helper-scripts.md`** — the `jw-align.sh`
  contract, the input shapes, and the exit codes
- **`$CLAUDE_PLUGIN_ROOT/references/hierarchy.md`** — the heading aliases that
  fill each card section, and the type definitions
