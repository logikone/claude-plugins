# Hierarchy Review Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a read-only review of a project's containers. A script finds the mechanical problems. A skill adds judgment and writes proposals. A plan command validates them.

**Architecture:** `jw-review.sh` with `jw-review.jq` follows `jw-align.sh`: files in, JSON out, no Jira call. A subagent fetches and saves the Jira pages. The skill reads only the `digest`, writes small proposals JSON, and `plan` renders the long document. A shared `jw-sections.jq` holds the section parser that both scripts use.

**Tech Stack:** bash 3.2, jq 1.6 built-ins, the plugin's `*-test.sh` harness, the Atlassian MCP search tool (called only by the agent).

**Spec:** `docs/superpowers/specs/2026-11-06-hierarchy-review-design.md`. Read it before Task 1.

## Global Constraints

- jq 1.6 built-ins only, and bash 3.2. Every test runs under jq 1.6 in the gate.
- A script makes no Jira call and never writes the cache. Output uses `jq -S -c`. Exit codes: 0 ok, 2 usage or invalid input, 3 retryable.
- `hierarchy.*` settings come from the shared file only.
- No cap drops an item or cuts a text. Every loop has a bound from the data. Every stop is loud.
- Plugin version 0.21.0 in `plugin.json` and `marketplace.json`.
- Prose follows the STE rules. Run `~/.claude/skills/ste/scripts/ste-lint.pl --no-advisory` on each new `.md` file.
- Fixtures use the key prefix `PROJ`, and `OTHER` for another project. No real issue keys, and no `DEMO`.
- Test files are named `*-test.sh` in `plugins/jira-workflow/scripts/tests/`. The validator finds them by that glob.
- Commit messages have a short subject and an STE body. No `Co-Authored-By` line. Push only when the user says so.
- Run `JQ_COMPAT_DIR=<dir with jq 1.6> bash ci/gate.sh` before the final commit.

## Review Focus

Inputs that the spec implies and no task states. Each has a test in the task named in brackets.

1. Custom open statuses such as "Proposed" and "Blocked" count as open. Only the Done category is closed. [Task 5]
2. A parent in another project is a parent. It never fires `no-parent` or `ready-to-close`, and its status drives `open-under-closed`. [Task 5]
3. A sub-task is not a child of an epic. Its parent is a story. [Task 5]
4. A description can be null, a markdown string, or an ADF object. A section label must own its line. [Task 5]
5. A dismissal label dismisses only the code it names, on the issue that holds it. A `catch-all` label and a dismissal label can sit on one container. [Task 5]
6. A site with no type above the Epic level gets `applies: false` and nothing else. [Tasks 3 and 5]

---

### Task 1: Shared section library and vocabulary

**Files:**
- Create: `plugins/jira-workflow/scripts/jw-sections.jq`
- Modify: `plugins/jira-workflow/scripts/jw-align.jq`, `jw-align.sh`, `jw-config.sh`
- Modify: `plugins/jira-workflow/references/hierarchy.md`, `settings.example.md`
- Test: `scripts/tests/jw-align-contract-test.sh`, `jw-config-test.sh`, `jw-align-test.sh`

**Interfaces:**
- Produces: `jw-sections.jq` defines `SECTION_KEYS`, `ALIAS`, `label_key`, `sections`, `desc_text`, `adf_text`, `strip`, `unwrap`, `blank`, `heading`, `trim_blank_lines`. Both scripts load it with `include "jw-sections";` and `jq -L "$SCRIPT_DIR"`.
- Produces: the key `admission_test` (headings "Admission test", "Admission rule") and the heading "Done when" under `ends_when`.

- [ ] **Step 1: Write the failing tests**
  - `jw-align-test.sh`: a container with a `## Done when` section reports no missing `ends_when`. A container with `## Admission test` fills `admission_test` when a rule requires it.
  - `jw-config-test.sh`: `required_sections` accepts `admission_test`. An unknown key still exits 2.
  - `jw-align-contract-test.sh`: the `ALIAS` table in `jw-sections.jq` matches the accepted-headings table in `hierarchy.md`, row by row.
- [ ] **Step 2: Run them and see the new cases fail**
  Run: `for t in jw-align jw-config jw-align-contract; do bash plugins/jira-workflow/scripts/tests/$t-test.sh | tail -n 3; done`
  Expected: FAIL on the three new cases only.
- [ ] **Step 3: Move the parser and add the vocabulary**
  Move the definitions listed under Produces from `jw-align.jq` into `jw-sections.jq` without a behavior change. Add the key and the headings. Make `jw-align.sh` pass `-L "$SCRIPT_DIR"`. Add `admission_test` to `_HIERARCHY_SECTION_KEYS` in `jw-config.sh`. Update the two tables in `hierarchy.md` and the key list in `settings.example.md`.
- [ ] **Step 4: Run the whole align family, under both jq versions**
  Run: `for t in jw-align jw-align-merge jw-align-prepare jw-align-contract jw-config alignment-wiring; do bash plugins/jira-workflow/scripts/tests/$t-test.sh | tail -n 1; done`, then the same with `PATH=<jq 1.6 dir>:$PATH`.
  Expected: every line `Results: <N> passed, 0 failed`. The old cases pass unchanged, which proves the refactor.
- [ ] **Step 5: Commit** `refactor(jira-workflow): share the section parser and add admission_test`

### Task 2: The `hierarchy.review` settings

**Files:**
- Modify: `plugins/jira-workflow/scripts/jw-config.sh`, `settings.example.md`
- Test: `scripts/tests/jw-config-test.sh`

**Interfaces:**
- Produces: `jw-config.sh hierarchy` prints a `review` object. Its defaults:
  - `catch_all_label` `"catch-all"`, and `catch_all_sections` `["purpose","admission_test"]`.
  - `catch_all_hints` `["improvement","misc","general","one-off","toil","debt"]`.
  - `stale_days` 90, `empty_grace_days` 14, `max_children_catch_all` 40, and `report_issue` null.
  - `max_age_days` `{"Epic":180,"Project":365}` and `max_children` `{"Epic":20,"Project":30}`.
- Rules: the two maps merge key by key with the defaults. A value of `0` exempts that type. `catch_all_sections` uses the section keys. Numbers are non-negative integers. The local file's `review` key is ignored, with the existing stderr line.

- [ ] **Step 1: Write the failing tests.** Defaults appear under `.review`. One invalid-value test per key, each exiting 2 with `hierarchy.review.<key> ...` on stderr. `{"max_age_days":{"Program":500}}` keeps `Epic` and adds `Program`. A local `review` block changes nothing.
- [ ] **Step 2: Run `bash plugins/jira-workflow/scripts/tests/jw-config-test.sh`.** Expected: the new cases FAIL.
- [ ] **Step 3: Add the defaults and the validation to `_HIERARCHY_DEFAULTS` and `_JQ_HIERARCHY`.** Document the keys in a table in `settings.example.md`.
- [ ] **Step 4: Run the test again.** Expected: PASS.
- [ ] **Step 5: Commit** `feat(jira-workflow): add the hierarchy.review settings`

### Task 3: `jw-review.sh`, `queries`, and `pages`

**Files:**
- Create: `plugins/jira-workflow/scripts/jw-review.sh` (mode 755), `jw-review.jq`
- Create: `scripts/tests/review-lib.sh` (fixture builders), `scripts/tests/jw-review-queries-test.sh`

**Interfaces:**
- Produces: `jw-review.sh queries --types FILE [--project KEY]` prints JSON lines. Each line has `name`, `kind` (`pages` or `count`), `tool` (`searchJiraIssuesUsingJql`), `jql`, `fields`, `maxResults` (50), and `save` (the file name). A `count` line adds `searchResultMode: "count"`. The queries are `containers`, `children`, and `recent-closed`. With no type above the Epic level it prints `{"applies":false}` and exits 0.
- Produces: `jw-review.sh queries --probe-from PREPARED_INPUT` prints `probe-1`, `probe-2`, and more lines. Each query holds 100 container keys. The keys belong to open containers with no open child. The command prints nothing when none exist.
- Produces: `jw-review.sh pages COUNT` prints `ceil(COUNT/50)+2`.
- Consumes: `jw-config.sh hierarchy` (`review.stale_days`), `jw-config.sh get default_project`.
- Fields: containers `summary status issuetype parent labels priority assignee description created updated`. Children `summary status issuetype parent labels created updated`. The other two `parent updated`.

- [ ] **Step 1: Write `review-lib.sh` and the failing test.**
  - JQL text for the standard fixture types. `containers` lists every type with level 1 or more, in level order. `children` is `issuetype not in (...)`. Both end `ORDER BY key ASC`.
  - Each name yields one `pages` line and one `count` line. The line count is 6.
  - Types with no level 2 or more give `{"applies":false}`.
  - The probe case: 250 empty containers give 3 probe queries, 6 lines. None gives 0 lines.
  - `pages`: 0→2, 1→3, 50→3, 51→4, 1000→22. `pages x` and `pages -1` exit 2.
  - A missing `--types` exits 2. An unknown flag exits 2.
- [ ] **Step 2: Run it.** Expected: FAIL with "No such file".
- [ ] **Step 3: Implement the dispatcher and the three modes.** Copy the `run_program` and `tag_file` pattern of `jw-align.sh`, with `jw-review:` in messages.
- [ ] **Step 4: Run it, and under jq 1.6.** Expected: PASS.
- [ ] **Step 5: Add `queries --probe-from`, `pages`, and `paginate` to the Commands section of the design.** Commit `feat(jira-workflow): add jw-review.sh queries and pages`

### Task 4: `prepare`

**Files:**
- Modify: `scripts/jw-review.sh`, `jw-review.jq`
- Test: `scripts/tests/jw-review-prepare-test.sh`

**Interfaces:**
- Produces: `jw-review.sh prepare --types FILE --containers FILE... --children FILE... [--recent-closed FILE...] [--probe FILE...]` prints `{types, containers, children, recent_closed, probe}`.
- Rules, as in `jw-align.sh prepare`: a page is a search response, a `nodes` object, or a bare array. A wrapped page fills the keys Jira omits: `parent` null, `labels` `[]`, `priority` and `assignee` null, `description` null. A bare array gets no fill. A key on two pages counts once, and the first page wins. A missing flag, an unreadable file, an empty file, invalid JSON, a repeated `--types`, or an unknown flag exits 2.

- [ ] **Step 1: Write the failing tests.** One case per rule above. A fill case for each omitted key. A bare array missing `labels` still reaches `check` and fails there. A scale case: 60 pages of 50 issues give 3000 keys, and none is dropped.
- [ ] **Step 2: Run it.** Expected: FAIL.
- [ ] **Step 3: Implement `prepare`.** Reuse the `PILE_FILL` idea of `jw-align.jq` with this key set.
- [ ] **Step 4: Run it, and under jq 1.6.** Expected: PASS.
- [ ] **Step 5: Commit** `feat(jira-workflow): add jw-review.sh prepare`

### Task 5: `check`

This task has four parts. Each part ends with its own run and commit.

**Files:**
- Modify: `scripts/jw-review.sh`, `jw-review.jq`
- Test: `scripts/tests/jw-review-check-test.sh`, which grows through parts 5a to 5d.

**Interfaces (all parts):**
- `jw-review.sh check [--today YYYY-MM-DD] [--expect NAME=N]... [FILE]`. The names are `containers`, `children`, `recent_closed`, `probe`. A count that differs from the records held exits 2, and the message names every name that differs.
- Input is the output of `prepare`. A required key that is missing, or a value of the wrong type, exits 2 and names the issue and the key. Required keys: containers `status issuetype parent labels priority assignee description created updated summary`; children `status issuetype parent labels created updated summary`, and `parent` carries `fields.status`; the other two `parent updated`.
- Report: `{meta, counts, findings, orphans, candidates, catch_alls, hints}`.
  - `meta`: `applies`, `today`, `project`, and the input counts.
  - `counts`: `by_code`, `by_type`, `dismissed`.
  - `findings`: `{code, level, key, type, summary}` plus `detail` when a rule needs it. Order: the `act` codes first, then the `notice` codes, in the order of the spec table, then by natural key.
  - `candidates`: for each `ready-to-close` finding and each marked catch-all, `{key, description}`.
- "Closed" is status category `done`. Everything else is open. A container is an issue whose type level is 1 or more. A marked container carries `review.catch_all_label`. `check` applies a dismissal before it counts.

#### 5a. Core: input, `applies`, `ready-to-close`, `empty-container`, `open-under-closed`

- [ ] **Step 1: Write the failing tests.**
  - `applies: false` for types with no level 2 or more, and no `findings` key.
  - A bad `--expect`: `containers=3` with 2 records exits 2 and names `containers`. A missing required key exits 2 and names it.
  - `ready-to-close`: all children closed fires. One open child does not. `Declined` counts as closed. A child in "Proposed" or "Blocked" counts as open (Focus 1). A sub-task whose parent is a story is no child of the epic (Focus 3).
  - `empty-container`: fires for In Progress at any age. For To Do it fires at `empty_grace_days` and not one day before. A container with only closed children does not fire it.
  - `open-under-closed`: an open issue whose nested parent is Done fires. A parent in another project is judged by its nested status only (Focus 2).
  - A container that is a marked catch-all never gets `ready-to-close` or `empty-container`.
- [ ] **Step 2: Run `bash plugins/jira-workflow/scripts/tests/jw-review-check-test.sh`.** Expected: FAIL.
- [ ] **Step 3: Implement `check_main` through the three rules.** One function per rule, so later parts add rules without a rewrite.
- [ ] **Step 4: Run the test, and under jq 1.6.** Expected: PASS.
- [ ] **Step 5: Commit** `feat(jira-workflow): add jw-review.sh check, part one`

#### 5b. `missing-section`

- [ ] **Step 1: Write the failing tests.** A required section that is absent fires. An ADF object description and a null description both work (Focus 4). A label that shares its line with text does not count. "Done when" satisfies `ends_when`. A Project needs `ends_when`, and a marked Project does not, because `catch_all_sections` replaces the rule. A catch-all without `admission_test` fires.
- [ ] **Step 2: Run it.** Expected: the new cases FAIL.
- [ ] **Step 3: Implement it with `jw-sections.jq` and the `required_sections` of `jw-config.sh hierarchy`.**
- [ ] **Step 4: Run it.** Expected: PASS.
- [ ] **Step 5: Commit** `feat(jira-workflow): add the missing-section rule`

#### 5c. The notices

- [ ] **Step 1: Write the failing tests.** For each code, one case at the threshold and one case one step below it:
  - `no-parent`: a container below the anchor level with a null parent fires. A parent in another project does not.
  - `stale`: only an Epic or Project in progress. The newest update among the container, its open children, and its recent and probed closed children counts. One recent close in a quiet epic prevents `stale`.
  - `long-running`: age counted in days from `created` to `--today`.
  - `too-large`: more open children than `max_children` for the type.
  - `catch-all-large`: more than `max_children_catch_all`.
  - A Program is exempt from `stale`, `long-running`, and `too-large`. A map value of `0` exempts a type. A marked container skips the three delivery rules.
- [ ] **Step 2: Run it.** Expected: the new cases FAIL.
- [ ] **Step 3: Implement the five rules.** Reuse the `days` helper idea of `jw-align.jq` for the date arithmetic.
- [ ] **Step 4: Run it, and under jq 1.6.** Expected: PASS.
- [ ] **Step 5: Commit** `feat(jira-workflow): add the notice rules`

#### 5d. Orphans, hints, dismissal, determinism

- [ ] **Step 1: Write the failing tests.**
  - `orphans`: every open child with a null parent, minus the `intake_types`, with `key summary type labels`.
  - `hints`: an unmarked container whose summary holds a `catch_all_hints` word, case-insensitive.
  - Dismissal: `review-ok-ready-to-close` on a container removes that finding and adds 1 to `dismissed`. The same label on another container does nothing. A label for another code does nothing. A `catch-all` label and a dismissal label can sit together (Focus 5). Every `act` code has one dismissal case.
  - Determinism: the report has the same bytes when the input arrays are in reverse order.
- [ ] **Step 2: Run it.** Expected: the new cases FAIL.
- [ ] **Step 3: Implement them.**
- [ ] **Step 4: Run it, and under jq 1.6.** Expected: PASS.
- [ ] **Step 5: Mutation audit.** Write a python script in the job's temp directory. It applies one change at a time to `jw-review.jq`: flip each comparison, drop each exemption, swap each code. Run `jw-review-check-test.sh` after each. Expected: every change fails the test. Add a test for each survivor and run again.
- [ ] **Step 6: Commit** `feat(jira-workflow): finish jw-review.sh check`

### Task 6: `digest`

**Files:**
- Modify: `scripts/jw-review.sh`, `jw-review.jq`
- Test: `scripts/tests/jw-review-digest-test.sh`

**Interfaces:**
- `jw-review.sh digest REPORT` prints plain text, tab-separated, with these sections in order: `== act`, `== notice`, `== orphans`, `== no-parent`, `== catch-all-hints`, `== candidate-text`. It reads the report only. It has no size limit.
- Each finding line: `code`, `key`, `type`, `status`, full `summary`. Each orphan sits in exactly one group. The group is the first shared label, else the most frequent title word that two or more orphans share, else `ungrouped`. Ties break by alphabetical order. `candidate-text` holds each candidate's full description.

- [ ] **Step 1: Write the failing tests.**
  - Completeness: every `(code, key)` pair of the report appears exactly once. Every orphan key appears exactly once.
  - A 300-character summary arrives uncut.
  - A candidate's multi-line description arrives whole.
  - Grouping: three orphans with a shared label share a group. Two with a shared title word share a group. One alone lands in `ungrouped`.
  - The same report gives the same bytes. An invalid report exits 2.
  - A size line goes to stderr, and no test fails on size.
- [ ] **Step 2: Run it.** Expected: FAIL.
- [ ] **Step 3: Implement `digest`.**
- [ ] **Step 4: Run it, and under jq 1.6.** Expected: PASS.
- [ ] **Step 5: Commit** `feat(jira-workflow): add jw-review.sh digest`

### Task 7: `plan`

**Files:**
- Modify: `scripts/jw-review.sh`, `jw-review.jq`
- Test: `scripts/tests/jw-review-plan-test.sh`

**Interfaces:**
- `jw-review.sh plan --report FILE --proposals FILE [--format json|md]`. The default is `json`.
- Proposal: `{kind, title, rationale, evidence[], actions[]}`. Kinds: `close`, `move`, `create`, `edit`, `label`. Actions: `move{issue,from,to}`, `create-container{ref,type,summary,parent,description,adopt[]}`, `edit-description{issue,text,expect_updated}`, `transition{issue,to,resolution?}`, `label{issue,add[],remove[]}`.
- Output `{plan_version:1, vocab:1, project, today, counts, findings, proposals, uncovered_act}`. `plan` sorts the proposals by kind order, first evidence key, then title, and then assigns `P1` to `Pn`. `--format md` renders all of it.
- Each rejection exits 2 and names the proposal. The rejections are:
  - an unknown key, or an action outside the vocabulary;
  - a `move` to a container at the wrong level, or with a null `to`;
  - a `create-container` whose parent is not exactly one level above its type;
  - a `@ref` that no earlier action creates;
  - a `transition` to Done for a container with an open child, unless the same proposal moves or closes that child first.

- [ ] **Step 1: Write the failing tests.** One case per rejection and one accepted case per action. Id stability: the same input in another order gives the same ids. `uncovered_act` lists exactly the `act` findings that no proposal cites. `md` mentions every proposal id and every finding key. A `@new-1` reference resolves.
- [ ] **Step 2: Run it.** Expected: FAIL.
- [ ] **Step 3: Implement `plan`.**
- [ ] **Step 4: Run it, and under jq 1.6.** Expected: PASS.
- [ ] **Step 5: Repeat the mutation audit of Task 5 on the rejection rules.**
- [ ] **Step 6: Commit** `feat(jira-workflow): add jw-review.sh plan`

### Task 8: `paginate`, termination, and scale

**Files:**
- Modify: `scripts/jw-review.sh`, `jw-review.jq`
- Test: `scripts/tests/jw-review-termination-test.sh`

**Interfaces:**
- `jw-review.sh paginate --state FILE [--expect-count N] PAGE_FILE` reads one saved page. It creates or updates the state file, with `pages`, `seen` (keys), and `cursors`. It prints `{done, cursor, pages, bound}`. `bound` is `ceil(N/50)+2` when `--expect-count` is given. `done` is true when `pageInfo.hasNextPage` is false.
- Exit 3 prints `{"error": ...}` on stdout and one line on stderr. The line names the state file. The errors are:
  - `cursor_repeat`: the cursor repeats.
  - `no_new_keys`: a page adds no new key while a next page is promised.
  - `page_bound`: `pages` passes `bound`.

- [ ] **Step 1: Write the failing tests.** A normal two-page run ends with `done: true`. Each of the three errors exits 3. The state file keeps the count across calls. A page that is not JSON exits 2.
- [ ] **Step 2: Add the scale test.** Generate 5000 issues and 500 containers with a jq program. Run `prepare`, `check`, `digest`, and `plan` over them under `timeout 10` each. Expected: all finish. Run it under jq 1.6 too.
- [ ] **Step 3: Run the test.** Expected: FAIL.
- [ ] **Step 4: Implement `paginate`.**
- [ ] **Step 5: Run it.** Expected: PASS. Fix any rule that takes quadratic time.
- [ ] **Step 6: Commit** `feat(jira-workflow): add jw-review.sh paginate and a scale test`

### Task 9: The fetcher agent

**Files:**
- Create: `plugins/jira-workflow/agents/jira-review-fetcher.md`
- Test: `scripts/tests/jira-review-fetcher-test.sh`

**Interfaces:**
- Frontmatter: `name: jira-review-fetcher`, a description that starts "Use this agent when" with one `<example>`, `model: claude-haiku-5-5`, `tools: ["Bash", "mcp__claude_ai_Atlassian__searchJiraIssuesUsingJql", "mcp__claude_ai_Atlassian__getJiraProjectIssueTypesMetadata", "ToolSearch"]`. The agent loads the two Atlassian tools with `ToolSearch` first.
- Runbook, in order: get the issue types and save them as `types.json`. Run `queries --types`. For each `count` line, run it and record the count. For each `pages` line, run it, and after each page run `paginate`. Read nothing from a saved file. Run `prepare`. Run `queries --probe-from`, fetch those pages the same way, and run `prepare` again with `--probe`. Last, print the status line.
- Stops: an inline result stops the run. A failed call is retried 3 times. The call budget is the sum of `pages` bounds plus 3 per query. The agent never asks a question.
- Status line: `{"ok":true,"input":PATH,"counts":{...},"complete":[...]}`, or `{"ok":false,"query":NAME,"reason":TEXT,"complete":[...],"saved":[...]}`. A second run skips the names in `complete`.

- [ ] **Step 1: Write the failing test.** The contract pins:
  - each command name, in the order `queries`, `paginate`, `prepare`;
  - the retry count, the budget rule, the inline stop, and "never asks";
  - both status shapes, and the `ToolSearch` mention.

  `bash ci/lint-skills.sh` must pass for the new file.
- [ ] **Step 2: Run it.** Expected: FAIL, no file.
- [ ] **Step 3: Write the agent.** Keep it a runbook, with no judgment steps.
- [ ] **Step 4: Run the test and `bash ci/lint-skills.sh`.** Expected: PASS.
- [ ] **Step 5: Commit** `feat(jira-workflow): add the jira-review-fetcher agent`

### Task 10: The skill and its reference

**Files:**
- Create: `plugins/jira-workflow/skills/jira-hierarchy-review/SKILL.md`, `references/hierarchy-review.md`
- Test: `scripts/tests/jira-hierarchy-review-skill-test.sh`

**Interfaces:**
- Frontmatter: `name: jira-hierarchy-review`, `version: 0.1.0`, `argument-hint: "[PROJ-KEY]"`, `allowed-tools: ["Bash", "Read", "Agent"]`.
- The description starts "This skill should be used when the user asks to". It names these phrases: "review my epics", "which epics can close", "clean up the hierarchy", "what epics am I missing", "are my epics right".
- Steps, as headings:
  - resolve the project;
  - dispatch `jira-review-fetcher`, and stop on `ok: false`;
  - run `check` with every `--expect` count;
  - run `digest` and read it;
  - write `proposals.json`, then run `plan`;
  - print a short summary and the plan path.

  The skill writes nothing to Jira in this release and says so.
- The reference holds:
  - the proposal schema and the vocabulary;
  - a guide to reading the digest;
  - the rule "never judge priority";
  - the rule "read a container's own text before you propose a close";
  - the rule "give each `act` finding a proposal or a one-line reason";
  - the plan file location: the path the user names, else the temporary directory, never a repository.

- [ ] **Step 1: Write the failing contract test**, in the style of `jira-align-skill-test.sh`. Its pins:
  - the command names, in order, and the phrases above;
  - `allowed-tools`, and a description that starts correctly and holds the trigger phrases;
  - the vocabulary kinds in the reference equal the kinds that `jw-review.jq` accepts;
  - every `references/` path that the skill names exists.
- [ ] **Step 2: Run it.** Expected: FAIL.
- [ ] **Step 3: Write the skill and the reference.** The skill names the scripts and the order only. Detail goes in the reference.
- [ ] **Step 4: Run the test, `bash ci/lint-skills.sh`, and `ste-lint.pl` on both files.** Expected: PASS and 0 violations.
- [ ] **Step 5: Commit** `feat(jira-workflow): add the jira-hierarchy-review skill`

### Task 11: Wiring, docs, and the version

**Files:**
- Modify: `skills/jira-groom/SKILL.md`, `skills/jira-routine/SKILL.md`, `README.md`, `CLAUDE.md`, `references/helper-scripts.md`, `references/hierarchy.md`, `.claude-plugin/plugin.json`, `.claude-plugin/marketplace.json` (repo root)
- Test: `scripts/tests/review-wiring-test.sh`

**Interfaces:**
- `jira-groom`: after the alignment step, when the pass finds orphans, offer `/jira-workflow:jira-hierarchy-review`. It never runs it unasked.
- `jira-routine`: a row in the skill table. The prompt adds these rules:
  - run the review, and stop at the first failure;
  - post the failure line, or the counts and the rendered plan, as a comment on `hierarchy.review.report_issue`;
  - only print when `report_issue` is unset.
- `helper-scripts.md`: a `jw-review.sh` section with every command, the exit codes, and the report keys. `hierarchy.md`: a short "What the review reads" part. `README.md` and `CLAUDE.md`: one paragraph each. `jira-done` gets one sentence that the review sweeps up what it misses.
- Version 0.21.0 in both manifests.

- [ ] **Step 1: Write the failing test.** The groom text names the skill and says it offers. The routine row exists and names `report_issue`. `helper-scripts.md` documents each command that the `jw-review.sh` usage text lists. The two manifests agree on 0.21.0. `README.md` and `CLAUDE.md` name `jw-review.sh`.
- [ ] **Step 2: Run it.** Expected: FAIL.
- [ ] **Step 3: Make the edits.** Run `ste-lint.pl --no-advisory` and `format-md-tables.py` on each changed file.
- [ ] **Step 4: Run the test and `bash ci/check-version-bumps.sh`.** Expected: PASS.
- [ ] **Step 5: Commit** `feat(jira-workflow): wire the hierarchy review into groom and routine (0.21.0)`

### Task 12: Gate and live acceptance

- [ ] **Step 1: Run the gate.** `JQ_COMPAT_DIR=<dir with jq 1.6> bash ci/gate.sh`. Expected: every stage PASS, `selftests` included.
- [ ] **Step 2: Live acceptance, read-only, with the owner's site.** Run `/jira-workflow:jira-hierarchy-review` on the target project. Expected: the run reproduces the manual pass and writes nothing to Jira. It lists:
  - the containers whose children are all closed;
  - the in-progress containers with no child;
  - the containers with no parent;
  - the open issues under closed containers.
- [ ] **Step 3: Record the result.** Report what the run found, what it missed, and the digest size, to the owner. Do not push. Wait for the word "push".
