---
name: jira-hierarchy-review
description: >
  This skill should be used when the user asks to "review my epics", "which epics
  can close", "clean up the hierarchy", "what epics am I missing", "are my epics
  right", or "review the containers in PROJ". Use it for any question about whether
  the Epics, Projects, Programs, and Strategic Initiatives of a project are still
  true: which ones can close, which are empty, which have no parent, which are too
  large, and which open issues need a container.
version: 0.1.0
argument-hint: "[PROJ-KEY]"
allowed-tools: ["Bash", "Read", "mcp__jira-workflow__review_fetch", "mcp__jira-workflow__superseded_scan"]
---

# Jira Hierarchy Review

Read [host instructions](../../references/hosts.md) before running this workflow.

Review the containers of one project. A script finds the problems. A tool of the plugin's mod
fetches the data. This skill reads a compact digest, adds judgment, and writes proposals that a
second script checks and turns into a plan. This release writes nothing to Jira.

## Invocation

```
/jira-workflow:jira-hierarchy-review
/jira-workflow:jira-hierarchy-review PROJ
```

## Rules that never bend

1. Review whole data or none. When the fetch reports a failure, stop. Never review partial data.
2. The digest lists every item that needs judgment. Never drop one, and never cut a summary.
3. Never judge priority.
4. Read a container's own text before you propose a close.
5. Give each `act` finding a proposal or a one-line reason.
6. This release writes nothing to Jira. The plan is advice for the owner, and it stays unstored.

The reference `$JW_ROOT/references/hierarchy-review.md` holds the digest guide, the
proposal schema, the vocabulary, and the full rules. Read it before Step 4.

## Workflow

Every step only reads Jira. Nothing here changes an issue.

### Step 1 — Resolve the project

An issue key names its project in the part before the hyphen. With no argument, use
`default_project`. Pass a project key to `resolve-project`, never an issue key. The command exits 2
when the project is not in `jira_projects`.

```bash
bash "${JW_ROOT}/scripts/jw-config.sh" resolve-project [PROJ]
```

Read the site's cloud id with `jw-cache.sh cloud-id get`. On exit 1, leave the cloud id out of
Step 2: the tool finds the site and caches its id. Run `date +%Y-%m-%d` once, and use that date in every later command. Run `mktemp -d` once. The
temporary directory holds the report and the plan, unless the user names another path.

### Step 2 — Fetch the data

Call the `mcp__jira-workflow__review_fetch` tool with `project`, the project key from Step 1, and
`cloud_id`, the cloud id from Step 1. The tool fetches every page, saves each one, and prepares the
input of `check`. It returns one status as JSON.

When `mcp__jira-workflow__review_fetch` is not available, stop and say that the mod did not load.
Name three causes: Claude Code older than 2.1.287, a session that is not a terminal, and a module
that failed to load. Fetch no page with any other tool, because a hand fetch can drop pages without
notice.

- `{"ok":false,...}`: stop. Say which query failed and why. When the reason is `cursor_repeat`,
  `no_new_keys`, or `page_bound`, the fetch does not end. Say so, and offer no resume. For any other
  reason, offer to call the tool again with the whole failure object as `previous`. The tool then
  skips the queries that finished and reuses their counts.
- `{"ok":true,"applies":false}`: say that the project defines no issue type above Epic, so
  nothing needs review. Stop.
- `{"ok":true,"input":...}`: go on. Note `input` and the four counts.

### Step 3 — Run check

```bash
bash "${JW_ROOT}/scripts/jw-review.sh" check --today <date> \
  --expect containers=N --expect children=N --expect recent_closed=N --expect probe=N \
  "<input>" > "<dir>/report.json"
```

Give every count from the status line. A count that differs from the records held exits 2 and
names the query with both numbers. Stop, and read the direction:

- The query held fewer than expected: pages are missing. Say which query, and offer to fetch again.
- The query held more than expected: the project changed during the fetch, because an issue appeared
  between the count and the last page. Say so, and offer to run the review again from Step 2.

### Step 4 — Read the digest

```bash
bash "${JW_ROOT}/scripts/jw-review.sh" digest "<dir>/report.json"
```

Read the whole output. Follow "Reading the digest" and "Rules of judgment" in the reference.

### Step 5 — Write the proposals and run plan

Follow `$CLAUDE_PLUGIN_ROOT/references/analysis-routing.md` inline for `review-hierarchy`.
Supply only the complete Step 4 digest after all four counts pass.
On fallback, write the proposals locally once. Decide
what to propose for each `act` finding, each group of orphans, each container with no parent, and
each catch-all or hint.
Run `jw-review.sh plan` on either path.

Write `<dir>/proposals.json`, a JSON array, in the schema of the reference. Then run `plan` twice:

```bash
bash "${JW_ROOT}/scripts/jw-review.sh" plan --report "<dir>/report.json" \
  --proposals "<dir>/proposals.json" --format json > "<dir>/plan.json"
bash "${JW_ROOT}/scripts/jw-review.sh" plan --report "<dir>/report.json" \
  --proposals "<dir>/proposals.json" --format md > "<dir>/plan.md"
```

When `plan` exits 2, it names the proposal and the fault. Fix that proposal and run again. Stop
after 3 tries and say which proposal failed.

### Step 6 — Report

Print a short summary. Name the project and the date. Give the number of findings for each code
and the number of proposals. List each `uncovered_act` finding with the reason for it. Print the
path of `plan.md` and `plan.json`. The plan goes where the user says. Without a path it goes in the temporary
directory, never a repository.

Then call `mcp__jira-workflow__superseded_scan` with the project. Print its pairs under the
heading `Possible overlaps (hints only)`, as the tool prints them. Each pair names an old open
issue and a newer issue that shares its text. A pair is a hint, and it adds no finding code. The
hints never enter `plan.json` or `plan.md`. When the tool is missing or returns an error, print
`Overlap hints skipped: <reason>`, and end the review as before.

Say that nothing changed in Jira. The owner decides which proposals to apply.

## References

- **`$JW_ROOT/references/hierarchy-review.md`** — the digest guide, the proposal schema,
  the action vocabulary, and the rules of judgment.
- **`$JW_ROOT/references/helper-scripts.md`** — the `jw-review.sh` commands and exit codes.
- **`$JW_ROOT/references/hierarchy.md`** — the section headings and the catch-all marker.
