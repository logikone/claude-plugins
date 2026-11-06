# Hierarchy review design

**Date:** 2026-11-06
**Status:** draft for review
**Scope:** project 1 of 3. Projects 2 and 3 get their own designs.

## Intent

A site that uses containers (Epic, Project, Program, Strategic Initiative) needs them to stay true as work changes. Today the plugin helps one issue at a time. It does not look at the containers themselves.

A manual pass on a live site showed the cost. The site had more than a hundred epics. Most open epics had no Project. Several epics held only Done issues and stayed open. Some epics were placeholders that existed only to give an issue a parent. Nobody could say why each epic existed or when it would end.

This design builds the review that finds those problems. That manual pass is the specification. The owner of the project decides what to do about each finding.

## The three projects

1. **Review** (this design). Read-only. It finds problems and proposes fixes.
2. **Apply.** It carries out approved proposals in Jira: move issues, create or edit containers, change status. It keeps an undo ledger and checks each change. A subagent runs the batch and returns a summary, because each Jira edit returns about 4 KB that the caller cannot trim.
3. **Priority and sprint planning.** An issue takes its priority from its chain. A script computes it, and sprint planning reads only the result.

Project 2 needs the plan format that this design defines. Project 3 is independent of both.

## What exists

- `jira-create` creates containers and settles their parent.
- `jira-done` walks the parent chain after a close, reads the parent's own definition of done, and offers to close the parent. It runs only when the close goes through the skill.
- `jw-align.sh check` judges each issue against its containers. It reports orphans, partial chains, and issues under a Done container. ADR 0004 keeps that judgment advisory and unstored.
- `hierarchy.required_sections` and the type guides say what a container must contain.
- `jw-align.sh prepare` and `check` set the pattern. The skill fetches, a script turns the data into rules, and the skill adds judgment.
- `jira-routine` and `jira-cron` run a skill on a schedule.

What is missing is a sweep over the containers. `jira-done` catches a parent only when the last child closes through the skill. Four cases slip past it. A child closed in Jira itself. A container that never had a child. An epic that grew without limit. A placeholder.

## Goals

- One review of a project's containers, with mechanical findings and judgment proposals.
- The same bytes for every teammate on the same Jira state, as in `jw-align.sh`.
- A plan whose items have stable ids, so project 2 applies it without parsing prose.
- Catch-all containers as a marked exception with their own rule.
- A low token cost. A script does every step that follows a rule. Cost never comes from dropping data.
- A review that always ends. A step that cannot finish stops with a clear failure.
- The review appears where people already work. `jira-groom` offers it, and a routine can run it every week.

## Non-goals

- No write to Jira. That is project 2.
- No priority logic. That is project 3.
- No change to the walk in `jira-done`.
- No stored judgment, per ADR 0004. The plan file is an artifact for the owner, and no later run reads it.
- No hook. A hook is a shell script and cannot call Jira.

## Anti-goals

- **A review that nags.** When a site has no type above the Epic level, the review says so and stops, as `jw-align.sh` does with `meta.applies`. An owner can dismiss a finding for good.
- **A report that hides data.** It shows counts first and groups by finding, but every list is complete. No cap cuts a list or a text.
- **A process that never returns.** Every loop has a bound that comes from the data, and every stop is loud (see "Termination").
- **A false "ready to close".** A container with an open child never gets that finding, and a dropped page of data never reaches a rule (see "The data"). The skill reads the container's own text before it proposes a close, as `jira-done` does. It never infers a definition of done from the children.
- **Treating a catch-all as a defect.** A marked catch-all gets its own rule, not the rule for a delivery epic.
- **Priority from ticket text.** The review never guesses priority.

## Constraints

- Scripts use jq 1.6 built-ins only, and bash 3.2.
- A script makes no Jira call and never writes the cache. Its report is a pure function of the input, the `hierarchy` settings, and `--today`.
- `hierarchy.*` settings come from the shared file only.
- Exit codes follow `jw-align.sh`: 0 ok, 2 usage or invalid input, 3 retryable.
- The gate (`ci/gate.sh`) passes, including the jq 1.6 pass.
- A new skill, script, and agent bump the plugin to 0.21.0 in `plugin.json` and `marketplace.json`.
- Prose follows the STE rules. Docs to update: `helper-scripts.md`, `hierarchy.md`, `settings.example.md`, the plugin `README.md`, and `CLAUDE.md`.

## Decisions made with the owner

- The review is advisory. The owner decides.
- Catch-all containers are allowed. They stay rare, carry an admission rule, and get a review.
- A container with an end condition is preferred over an open-ended one.
- Scope creep must have a bound. A container is not open-ended unless it is a marked catch-all.
- A write to Jira needs approval. That belongs to project 2.
- Token cost matters. Scripts do the work, and skills and agents call them.
- Missing data is worse than extra tokens. No cap may drop an item or cut text.
- A process may fail, but it may not hang. It must stop and say why.

## Decisions I made (my calls, for the owner to check)

The sections below give the detail. In short:

- **Names.** Script `jw-review.sh` with `jw-review.jq`, skill `jira-hierarchy-review`, agent `jira-review-fetcher`.
- **Commands.** `queries`, `pages`, `paginate`, `prepare`, `check`, `digest`, and `plan`.
- **Marker and dismissal.** A catch-all is a container with the label `catch-all`. A label `review-ok-<code>` dismisses one finding on one issue.
- **Section vocabulary.** Add `admission_test` ("Admission test", "Admission rule"). Accept "Done when" as a heading for `ends_when`, because live containers already use it.
- **Per-level thresholds.** `long-running`, `too-large`, and `stale` apply to Epics and Projects only, with the defaults below.
- **A grace period.** `empty-container` waits 14 days for a container that is not in progress.
- **No fetch cap.** Server-side counts guard completeness instead.
- **The weekly routine posts a Jira comment** on an issue that the settings name. It is optional.

## Token efficiency

The rule: a script does every step that follows a rule. A skill or agent runs a script, reads its output, and judges. No raw Jira response enters the main thread.

Efficiency comes from projection, not from truncation. A script leaves out fields that no rule or judgment needs. It never leaves out an item, and it never cuts a text.

- **`queries`** prints the exact fetch calls: tool, JQL, fields, page size, and the file name to save as. The skill or agent runs them as written and reasons about none of them.
- **`digest`** gives the model a compact table, not Jira JSON. It holds every item that needs judgment, with its full summary. A `ready-to-close` candidate and a catch-all show their full description, because the skill must read a container's own text before it proposes a close. Each orphan appears in exactly one group. Groups come from labels and repeated title words, and an `ungrouped` group holds the rest.
- **`plan`** renders the plan document. The model writes the proposals as small JSON and a short summary. It does not write the long document.
- **`jira-review-fetcher`** is a subagent on a small model. It runs the `queries`, saves each answer as a file, runs `prepare`, and returns one status line with the input path and the counts. Raw pages never reach the main thread. A page small enough to return inline cannot be saved without retyping it. The agent then asks for the same page again with all fields, which the tool saves. If the page still comes back inline, the agent reports that case and stops.
- **The skill stays short by design.** It names the scripts and the order. Detail lives in references that load on demand. No test caps its length.

No size limit applies at run time. The tests measure sizes on a fixture and print them, so a regression is visible. They never fail on size. They do fail when the digest omits an item that `check` reported (see "Verification").

## The commands

All commands follow `jw-align.sh`: files in, JSON out, exit codes 0, 2, and 3.

- `queries --types types.json [--project KEY]` prints the fetch plan as JSON lines. Each query has a count line and a pages line. The count line comes first, because its answer sets the page bound.
- `queries --probe-from PREPARED_INPUT` prints the plan for the `probe` queries. It selects the open containers that have no open child, in key order, 100 to a query. It prints nothing when none qualifies.
- `pages COUNT` prints the page bound `ceil(COUNT / 50) + 2` for a query that the server counted.
- `paginate --state FILE [--expect-count N] PAGE_FILE` reads one saved page, keeps the paging state, and says whether the query is done. It enforces the rules in "Termination".
- `prepare` joins the saved answers into the input of `check`, as `jw-align.sh prepare` does. Flags: `--types`, `--containers`, `--children`, `--recent-closed`, and `--probe`, each repeatable for pages.
- `check [--today YYYY-MM-DD] --expect NAME=N ... FILE` runs the rules and prints the report. It exits 2 when a count from `--expect` differs from the count of records that it holds.
- `digest REPORT` prints the compact table for judgment. It has no size limit.
- `plan --report REPORT --proposals FILE [--format json|md]` validates the proposals and prints the plan. The command is not `merge`, because it does not union chunks.

### The plan

`plan` prints one object:

- `plan_version` (1) and `vocab` (1, the action vocabulary).
- `project`, `today`, and `counts` per finding code.
- `findings`, as compact references to the report.
- `proposals`, each with an id that `plan` assigns.
- `uncovered_act`, the `act` findings that no proposal cites. They stay visible. They are not an error.

`plan` sorts the proposals by kind (close, move, create, edit, label), then by the first evidence key, then by title. It then assigns the ids `P1` to `Pn`. The same input gives the same ids. The model never writes an id.

## The data

The skill or the fetcher follows the recipe in `alignment-fetch.md`: pages of 50, saved as files, never copied by hand. The cap of 300 issues in that recipe does not apply. A site with many open issues pages as far as it needs, and a count guards each query.

`queries` emits each query twice, once for the pages and once with `searchResultMode: count`. The counts go to `check --expect`. A dropped page therefore exits 2 and names the query. No rule runs on partial data.

| Name            | Query                                                                                     | Fields                                                                                   |
| --------------- | ----------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------- |
| `containers`    | open issues of every type with level 1 or more                                            | type, status, parent, labels, priority, assignee, description, created, updated, summary |
| `children`      | open issues of every other type                                                           | summary, type, status, parent (with its status), labels, created, updated                |
| `recent-closed` | closed issues below Epic level, resolved within `stale_days`, with a parent               | parent, updated                                                                          |
| `probe`         | every child of every open container that has no open child, in any project and any status | parent, updated, status                                                                  |

`types` comes from the project's issue types with their levels.

The `children` query is scoped to one project, so an open child in another project reaches `check` only through the probe. The probe asks for every child, closed or open, whatever its project. `check` counts an open probe record as an open child. A container therefore never gets `ready-to-close` or `empty-container` while it has open work in another project.

## Termination

Every loop has a bound that comes from the data. A stop is loud, never silent. Nothing waits for input that may never come.

- **Paging.** The fetcher follows the cursor until the server reports the last page. The number of pages it may take is `ceil(count / page size) + 2`, from the server count of that query. It stops with exit 3 and names the query when:
  - a cursor repeats;
  - a page adds no new key while a next page is promised;
  - the page count passes the bound.
- **Counts.** `check` compares each `--expect` count with the records that it holds. A difference exits 2 at once. No retry happens inside a script.
- **Retries.** The fetcher retries a failed Jira call at most 3 times, with a pause. It then stops and reports the failing query and the pages already saved.
- **Resume.** `queries` gives each query a name, and the fetcher reports which names are complete. A second run starts from the incomplete ones. Saved pages are never fetched again.
- **A final line.** The fetcher always ends with one status line, for success or for failure. It never asks the user a question.
- **Call budget.** The fetcher's total number of Jira calls is the sum of the page bounds plus 3 retries for each query. It stops at that number and reports. If the agent format allows a turn limit, the agent sets it to that number plus a margin.
- **Scripts.** A script reads finite files and calls no tool. The jq programs use no recursion that depends on the data, so they end. A test runs a large synthetic input and requires a finish within a time limit. That guards against a rule whose cost grows with the square of the input.
- **The routine.** The weekly recipe stops at the first failure and posts the failure line. It does not retry beyond the limits above.

A stop never turns into a smaller report. The review either holds all the data or it says that it does not.

## Mechanical findings

`check` prints one finding per issue and rule. "Closed" means the status category is Done, so Declined counts as closed. A marked catch-all skips every rule marked "no catch-all". A label `review-ok-<code>` on the issue that a finding names removes that finding. `check` counts it under `dismissed`.

| Code                | Fires when                                                                                                                                                                               | Level  |
| ------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------ |
| `ready-to-close`    | An open container has at least one child, and every child is closed. No catch-all.                                                                                                       | act    |
| `empty-container`   | An open container has no child of any status, and is in progress or older than `empty_grace_days`. No catch-all.                                                                         | act    |
| `open-under-closed` | An open issue sits under a container that is closed.                                                                                                                                     | act    |
| `missing-section`   | A container lacks a section that its rule requires.                                                                                                                                      | act    |
| `no-parent`         | A container below the anchor level has no parent.                                                                                                                                        | notice |
| `stale`             | An Epic or Project in progress has had no update in `stale_days`. The newest update of the container, its open children, and its recent and probed closed children counts. No catch-all. | notice |
| `long-running`      | An open container is older than `max_age_days` for its type. No catch-all.                                                                                                               | notice |
| `too-large`         | An open container has more open children than `max_children` for its type. No catch-all.                                                                                                 | notice |
| `catch-all-large`   | A marked catch-all has more than `max_children_catch_all` open children.                                                                                                                 | notice |

The levels `act` and `notice` only shape the report. `act` means a change is probably needed.

A marked container uses `catch_all_sections` in place of the `required_sections` rule of its type. A catch-all of type Project therefore never needs `ends_when`.

The report also carries:

- counts per code and per type;
- the orphan list, which is every open issue below Epic level with no parent, minus the `intake_types`. This rule is simpler than the alignment verdict. `jw-align.sh check` stays the judge of a chain.

### Settings

All keys live under `hierarchy.review` in the shared file:

| Key                      | Default                                                         |
| ------------------------ | --------------------------------------------------------------- |
| `catch_all_label`        | `"catch-all"`                                                   |
| `catch_all_sections`     | `["purpose", "admission_test"]`                                 |
| `catch_all_hints`        | `["improvement", "misc", "general", "one-off", "toil", "debt"]` |
| `stale_days`             | `90`                                                            |
| `max_age_days`           | `{"Epic": 180, "Project": 365}`                                 |
| `max_children`           | `{"Epic": 20, "Project": 30}`                                   |
| `max_children_catch_all` | `40`                                                            |
| `empty_grace_days`       | `14`                                                            |
| `report_issue`           | unset                                                           |

A type that the two maps do not list is exempt from `long-running` and `too-large`. `stale` applies to the types that `max_age_days` lists. A Program or a Strategic Initiative therefore never fires these rules unless the owner adds it. `catch_all_hints` marks an unmarked container as a catch-all candidate for the digest. It does not change any rule.

## Judgment

The skill adds what a rule cannot. It reads the digest, not the raw data. Each item cites evidence keys.

- Themes among the orphans and among containers with no parent. Propose a new container or a parent.
- Containers that overlap or duplicate each other.
- Vague containers, and the candidates that `catch_all_hints` flags. Propose a marker, a split, or a dissolve.
- For each `ready-to-close` candidate, whether the container's own text agrees.
- For each `missing-section`, a draft of the section from the container's own text and its children. The draft is marked, and the owner edits it before approval. The skill never invents a definition of done.
- An issue that fits another container better.

The skill never judges priority. It gives each `act` finding a proposal or an explicit "no action" line with a reason.

## Proposals and the action vocabulary

The skill writes proposals as a JSON array. Each proposal has a `kind`, a `title`, a `rationale`, `evidence` keys, and an `actions` array. The vocabulary is closed. Project 2 executes it.

- `move`: `issue`, `from`, `to`. `to` is a container exactly one level above the type of `issue`. It is never null in version 1.
- `create-container`: `ref` (a name that is local to the plan, such as `new-1`), `type`, `summary`, `parent`, `description` (markdown), `adopt` (keys to move in). A later action in the same plan names the new container as `@new-1`.
- `edit-description`: `issue`, `text` (the whole new description, in markdown), `expect_updated` (the `updated` value that the plan saw). Project 2 stops if the issue changed since.
- `transition`: `issue`, `to` (a status name: `Done`, `Declined`, or `Backlog`), and `resolution` as an optional hint. Project 2 reads the transitions that the workflow offers. It asks the owner when a transition needs a resolution that the plan lacks.
- `label`: `issue`, `add` (a list), `remove` (a list).

`plan` rejects, with exit 2 and a message that names the proposal:

- a key that is not in the report;
- an action outside the vocabulary;
- a `move` to a container at the wrong level;
- a `create-container` whose parent is not exactly one level above its type;
- a `@ref` that no earlier action creates;
- a `transition` to Done for a container that has an open child, unless the same proposal moves or closes that child first.

Project 2 may add vocabulary entries. It may not change an entry without raising `vocab`.

## Using it automatically

- `jira-groom` offers the review when its backlog pass finds orphans. Groom reads only backlog issues and exempts epics, so it does not fetch containers.
- The skill description names the phrases people use: "review my epics", "which epics can close", "clean up the hierarchy", "what epics am I missing".
- A recipe for `jira-routine` runs the review each week. It posts the counts and the rendered plan as a comment on the issue that `report_issue` names, because a cloud run cannot keep a file. With `report_issue` unset, the routine only prints. The routine follows the limits that `jira-routine` already states for the plugin scripts and jq.
- `jira-done` stays as it is. The review sweeps up what it misses, and the docs say so.

## Verification

- A fixture per finding code. Each has one case at the threshold, one case one step below it, and one catch-all exemption.
- A closed-child case where every child is Declined.
- A dismissal case for each `act` code.
- A site with no type above the Epic level reports `meta.applies: false`.
- A dropped page: `check` exits 2 when an `--expect` count differs.
- `plan` has one rejection test per rule above, and an id-stability test.
- A completeness test: every `act` finding, every orphan, and every candidate that `check` reports appears in the `digest`, exactly once. Another test does the same for the `plan` document.
- Termination tests: a repeated cursor, a page with no new key, and a page count past the bound each exit 3 and name the query. A failing call stops after 3 retries.
- A size report: the tests print the digest and plan sizes for a fixture of 300 issues and 60 containers. No test fails on size.
- A scale test: a synthetic input of 5000 issues and 500 containers finishes `check`, `digest`, and `plan` within 10 seconds under jq 1.6. These numbers are my calls.
- A mutation audit of the rules, as for `jw-align.sh`.
- Contract pins for the skill and the docs, as for `jira-align`.
- Live acceptance, read-only, on a site shaped like the manual pass. The run must reproduce that pass. It finds containers whose children are all closed, empty containers that are in progress, containers with no parent, and open issues under closed containers. The owner supplies the site.

## Left to the builder

- The jq structure, and whether `jw-review.jq` shares code with `jw-align.jq`.
- The wording of the fetch recipe and the report layout.
- The names of the fixtures and the split into implementation stages.
- The exact messages of each rejection.
- The grouping method for orphans in the digest, as long as it is a script and gives the same output for the same input.

## Known limits

- The review reads descriptions, so a label that is not on its own line can hide a section, as in `jw-align.sh`.
- `updated` on a container changes only when someone edits the container. The `stale` rule therefore counts the children's updates too.
- The fetcher cannot copy a page that comes back inline, and it never does. The tool saves only a large result, so the fetcher asks again for the same page with all fields, which is large. The run stops if the page still comes back inline.
- The weekly routine works only where the routine environment has the plugin scripts and jq.
