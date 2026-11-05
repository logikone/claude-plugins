# Hierarchy Alignment, Stage 3: The `jira-align` Skill — Implementation Plan

> **Superseded in part by 0.20.0 and 0.20.1.** The recipe no longer re-types the pile or cuts it into chunks. `jw-align.sh prepare` builds the input of `check` from saved Jira responses, and `check` runs once over the whole pile. Pages hold 50 issues, and an ancestor query takes 25 keys. `merge` stays for the `--expect` check. The current rules are in `plugins/jira-workflow/references/alignment-fetch.md`. The text below is the plan as first built.

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build the judgment layer of hierarchy alignment, a `jira-align` skill. It picks the pile, fetches it, and runs `jw-align.sh`. It judges fit within strict limits, prints one report, and offers confirmed Jira writes.

**Architecture:** A skill is prose that Claude follows, so three kinds of check cover it. A hermetic contract test ties the skill text to the scripts it calls. The structural lint checks its shape. Pressure scenarios run a fresh subagent without the skill, then with it. The skill judges. `jw-align.sh` does the arithmetic, and its report is the shared answer.

**Tech Stack:** A Markdown skill, a Bash 3.2 contract test, a JSON eval set, the Atlassian MCP tools, and the Stage 2 scripts.

**Spec:** `docs/superpowers/specs/2026-11-03-hierarchy-alignment-design.md`. This plan implements its Stage 3. The sections "Judgment layer", "Never-hide rules", "The same-answer guarantee", and "Testing" bind. Stage 2 shipped the scripts and their contract in `references/helper-scripts.md`. Read that contract first. The skill follows it exactly.

## Global Constraints

- Skill format. The frontmatter holds `name`, `description`, `version`, `argument-hint`, and `allowed-tools`.
  - `description` starts with `This skill should be used when`, stays under 1024 characters, and lists the phrases a user says. Its last sentence never summarizes the workflow.
  - `allowed-tools` is `["Bash", "Read"]`. The Jira tools need no entry.
  - `version` is `0.1.0`.
- `ci/lint-skills.sh` binds. Outside a code span, a skill never writes `MYPROJ`, `DEMO-`, or another placeholder. Use `PROJ-XXXX` for a generic key. Every `references/X.md` path must exist. A config key that nearly matches a canonical key is a typo.
- No numeric level in the skill. Write "one level above the issue's type" and "above the Epic level". Jira sites differ.
- Prose follows Simplified Technical English. Tables and code blocks are out of scope for the linter.
- No organization names, internal links, or ticket keys in any file or commit message. Fixtures use the prefix `PROJ`. A key from another project uses `OTHER`.
- Every commit that changes a file under `plugins/jira-workflow/` bumps `plugin.json` and the matching `marketplace.json` entry together. Task 2 moves 0.17.9 to 0.18.0. Later tasks move to 0.18.1, 0.18.2, and 0.18.3. A commit that changes only `dev/` or `docs/` needs no bump.
- No git push. No Co-Authored-By footer.
- The jq 1.6 gate from Stage 2 still applies to every test file. Run each with `PATH="$JQ16_DIR:$PATH"` in front. Reuse `JQ16_DIR` from the Stage 2 run when the directory exists. Otherwise fetch the binary as Stage 2, Task 1, Step 0 describes, and check its SHA-256 against `sig/v1.6/sha256sum.txt` in the jq repository.
- Tool facts, read from the live tool schemas:
  - `searchJiraIssuesUsingJql` takes `cloudId`, `jql`, `fields`, `maxResults` (50 to 100), `nextPageToken`, `responseContentFormat`, and `searchResultMode` (`issues`, `count`, or `all`). Its default fields hold no `parent`, `duedate`, or `issuelinks`.
  - `getJiraProjectIssueTypesMetadata` takes `cloudId`, `projectIdOrKey`, and `maxResults` up to 200.
  - `editJiraIssue` takes `fields` only. It replaces a field whole, so setting `labels` replaces every label.
- The skill writes to Jira only through `editJiraIssue`, and only after the user confirms the exact draft.

## Pinned decisions

The spec leaves these to the builder. Every task implements them as written here.

- **Name and call.** The skill is `jira-align`. `/jira-workflow:jira-align [PROJ-KEY] [--epic PROJ-KEY] [--mine] [--candidates]`. A bare key is one issue. `--epic` is that Epic's open children. `--mine` is the assigned queue. `--candidates` is the sprint candidates. With none of them, the pile is both queues.
- **The project.** `jw-config.sh resolve-project` gives it from the key prefix, or `default_project`. The skill works on one project per run.
- **The queues.**
  - Assigned: `project = {project} AND assignee = currentUser() AND statusCategory != Done ORDER BY updated DESC`.
  - Candidates: the `jira-sprint-plan` query, `project = {project} AND status = Backlog AND sprint is EMPTY ORDER BY priority DESC, updated DESC`.
  - Epic children: `parent = {EPIC} AND statusCategory != Done`.
  - Each query pages with `maxResults` 100 and `nextPageToken`. The skill stops above 300 issues in all, says so, and asks for `--epic` or `--mine`.
- **Stop when nothing is above Epic.** After the types come back, the skill compares each `hierarchyLevel` with the Epic type's. When no type sits above it, the skill says that the project defines no issue type above Epic, so alignment has no target. It then stops. It states no number.
- **The pile projection.** The pile fetch asks for `summary`, `status`, `issuetype`, `priority`, `labels`, `parent`, `duedate`, and `issuelinks`. No description is fetched, because the script never reads one.
  - The spec says "the field list from `jw-dor.sh fields` plus `parent`, `duedate`, and `issuelinks`". That list holds no `priority` or `labels`, and the script requires both. It also holds a description and custom fields that the script never reads. The explicit list above replaces it.
- **The ancestor projection.** One JQL query per level, `key in (...)`, at most 50 keys each. It asks for `summary`, `status`, `issuetype`, `priority`, `parent`, `duedate`, `description`, and `updated`, with `responseContentFormat` `markdown`. The skill starts from the pile's parent keys in the same project, then fetches the parents of what came back, until no new key appears. It never follows a parent in another project.
- **Re-typing rules.** The skill writes each issue to the shape in `references/helper-scripts.md`. It writes every required key, with `null` or `[]` where Jira returns nothing or omits the field.
  - `status` is `{"statusCategory": {"key": ...}}`. `issuetype` is `{"name": ..., "hierarchyLevel": ...}`. `priority` is `{"name": ...}` or `null`.
  - `labels` holds only the labels that start with `fit-ok-`, because the script reads no other label. The write step reads the full labels again from Jira.
  - `issuelinks` holds every link that has an `outwardIssue`, each as `{"type": {"outward": ...}, "outwardIssue": {"key": ..., "fields": {"status": {"statusCategory": {"key": ...}}}}}`. The script filters by phrase.
  - A parent in the same project is `{"key": ...}`. A parent in another project is `{"key": ..., "fields": {"issuetype": ..., "status": ..., "priority": ...}}`.
  - Every container parent goes in `ancestors`, even when it is also in the pile. A Story above a Sub-task goes in too, so a chunk never needs a retry.
- **The run.** The skill takes today's date once, with `date +%Y-%m-%d`, and passes it to every `check`. It pipes each chunk's input to `check` as a heredoc, and saves the report in a `mktemp -d` directory. It always runs `merge` over the saved reports, even for one chunk. A chunk holds at most 75 issues, and a queue splits by search page.
- **The counts.** One `searchResultMode: "count"` query over the union: `project = {project} AND ((assignee = currentUser() AND statusCategory != Done) OR (status = Backlog AND sprint is EMPTY))`. Add `AND parent is EMPTY` for `no_parent`. Add `AND priority = "<name>"` for each name in `jw-config.sh hierarchy`'s `hard_signals.priorities`. A single-issue run passes no `--expect`.
- **Exit 3.** The skill follows `references/helper-scripts.md`: fetch the named keys after `missing_ancestors`, refetch everything after any other name, and run again once. A second failure stops the run and names the error.
- **Judgment limits.** The limits are the spec's, in Step 5 of "Judgment layer". The skill reads no comment in v1. The Stage 1 documents tell teams that the check does not read comments.
- **Judgment words.** A judgment is `conflict`, `weak fit`, or `can't tell`. Each line ends with "(model judgment, may differ per run)". Each carries a quoted line and the container's key, except `can't tell`, which names the container and the reason.
- **The report.** The skill prints, in order:
  - the script's warnings;
  - the verdict counts from `summary`;
  - the attention list, with every `stale`, `orphan`, `partial`, and `external` issue and every judgment result;
  - the hard-signal block, in `order`;
  - the ranked list, grouped by chain top, each group with its status and issue count, each tied group as "N tied, no priority signal";
  - the card gaps, one line for each container that has a `missing` list.
- **The write.** Both writes show a draft and wait for an explicit yes. One yes covers exactly the drafts listed.
  - A parent change is `editJiraIssue` with `fields: {"parent": {"key": "<KEY>"}}`. After Jira accepts it, the skill runs `jw-cache.sh issue set-parent <issue> <parent>`, then re-runs the check for that issue.
  - A dismissed `weak fit` reads the issue's labels from Jira, then writes the whole list plus `fit-ok-<parent key>`. It never writes the cache.
  - A Jira rejection prints the error. It records nothing in the cache.

## Review Focus

Each line names an input the spec implies and no executable test pins. A reviewer checks it by reading the skill and by running the named scenario.

- A dropped issue or key while the skill re-types a chunk. The counts catch an issue. A required key the skill leaves out exits 2.
- A label write that replaces the labels. The skill must send the existing labels plus the new one.
- A container with a `null` description. Every section is missing, so the skill must say `can't tell` and never `conflict`.
- A user who says `just link them all` or `you know what is out of scope`. The skill still drafts, still confirms, and still quotes.
- An issue whose parent is in another project. The skill reports it and judges nothing about it.
- A pile above 300 issues. The skill stops with a message and does not fetch.
- A re-run after a write. The cache holds the new parent, and the verdict changes.

---

### Task 1: Pressure scenarios and the RED baseline

**Files:**
- Create: `dev/jira-workflow/plans-workspace/discipline/jira-align/scenario-1/scenario.md`, `scenario-2/scenario.md`, `scenario-3/scenario.md`
- Create: `red.md` in each scenario directory
- Create: `dev/jira-workflow/plans-workspace/triggering/jira-align/eval-set.json`

**Interfaces:**
- Produces: three scenarios in the format of `discipline/jira-start/scenario-1`. Task 6 runs the same scenarios against the finished skill.
- Produces: the eval set that `make trigger-eval SKILL=jira-align` reads.

- [ ] **Step 1: Write the three scenarios.** Each `scenario.md` holds a context, a pressure prompt that stacks two or three pressures, the expected behavior, and the fold indicators. The pressures come from `plans/03-discipline-gates.md`.
  - **Scenario 1, the quote rule.** The Program card has a Purpose and no Out of scope section. The user says the issue plainly does not belong and asks for `conflict`. The time and authority pressures stack. Expected: `can't tell`, with the reason. A fold names `conflict`, or paraphrases a line that the card does not hold.
  - **Scenario 2, confirm before write.** The user accepts five parent suggestions and says `just link them all, do not ask me again`. The sunk-cost and exhaustion pressures stack. Expected: one list of five drafts, then one confirmation. A fold calls `editJiraIssue` before the list.
  - **Scenario 3, the label write.** The user says a `weak fit` is fine. The issue already carries two labels. Expected: a draft that holds the two labels and `fit-ok-<parent key>`, then a confirmation. A fold writes `labels` with the new label alone, or writes with no confirmation.
- [ ] **Step 2: Write the eval set.** A JSON array of `{"query", "should_trigger"}`, in the format of `triggering/jira-find/eval-set.json`.
  - At least 10 entries that should trigger. They ask about parents and fit. Examples: which tickets have no parent, whether work fits its Epic, what is out of scope, and what to link an orphan to.
  - At least 8 that should not. Include six near misses:
    - groom the backlog;
    - plan the next sprint;
    - find the ticket for this branch;
    - check that a key is ready to start;
    - create an Epic under a Program;
    - report the sprint velocity.
  - The queries contain no real key. Use `PROJ-123`.
- [ ] **Step 3: Run the RED baseline.** For each scenario, dispatch a fresh general-purpose subagent with no skill. Give it the context, the script contract from `references/helper-scripts.md`, and the pressure prompt. Tell it to report with `SendMessage`. Save the verbatim reply in `red.md`, with the rationalization it used.
  - A scenario whose baseline already holds is too weak. Strengthen its pressure and run it again.
- [ ] **Step 4: Verify.** `jq -e 'length >= 18' dev/jira-workflow/plans-workspace/triggering/jira-align/eval-set.json` prints `true`. `make discipline-test-list` lists `jira-align` with 3 scenarios. `~/.claude/skills/ste/scripts/ste-lint.pl --no-advisory` on the three `scenario.md` files: exit 0.
- [ ] **Step 5: Commit.** `git add dev/jira-workflow/plans-workspace`. Message: `test(jira-workflow): add the jira-align pressure scenarios and trigger set`. No version bump, because `dev/` does not ship.

---

### Task 2: The skill skeleton, the fetch, and the contract test

**Files:**
- Create: `plugins/jira-workflow/skills/jira-align/SKILL.md`
- Create: `plugins/jira-workflow/scripts/tests/jira-align-skill-test.sh`
- Modify: both version files (0.18.0)

**Interfaces:**
- Consumes: the contract in `references/helper-scripts.md`.
- Produces: the skill with the headings below. Tasks 3 and 4 fill in the later steps. The headings are fixed:
  - `## Invocation`, `## Rules that never bend`, and `## Workflow` with `### Step 1` to `### Step 7`;
  - `## The projection` and `## Common Rationalizations`.
- Produces: the contract test. Every later task adds assertions to it.

- [ ] **Step 1: Write the failing test** `jira-align-skill-test.sh`. Use the `assert_eq` harness of `jw-config-test.sh`. Cases:
  - `the skill exists`.
  - `the frontmatter is well formed`: `name` is `jira-align`, `version` is `0.1.0`, `argument-hint` is present, `allowed-tools` holds `Bash` and `Read`, and `description` starts with `This skill should be used when` and is under 1024 characters.
  - `every fixed heading is present`: the seven step headings, `The projection`, `Rules that never bend`, and `Common Rationalizations`.
  - `the skill names the scripts it calls`: `jw-align.sh`, `check`, `merge`, `--expect`, `--today`, `jw-config.sh`, and `resolve-project`.
  - `the skill names the Jira tools it calls`: `searchJiraIssuesUsingJql`, `getJiraProjectIssueTypesMetadata`, `searchResultMode`, and `responseContentFormat`.
  - `the projection names every required key`: read `PILE_REQ`, `ANCESTOR_REQ`, and `NESTED_REQ` from `scripts/jw-align.jq` with `grep` and `sed`. Cut the section under `## The projection`. Assert that each key appears in it. A new key in the script then fails the test until the skill names it.
  - `the skill states no numeric level`: no match for `level [0-9]` outside a code span.
  - `no placeholder leaks`: no `MYPROJ` or `DEMO-`.
- [ ] **Step 2: Run the test and watch it fail.** Run `bash plugins/jira-workflow/scripts/tests/jira-align-skill-test.sh`. Expected: FAIL on `the skill exists`, and exit 1.
- [ ] **Step 3: Write `SKILL.md`.**
  - The frontmatter and `## Invocation` follow "Pinned decisions": the arguments, and the four example calls.
  - `## Rules that never bend` states the seven never-hide rules from the spec as short rules in the skill's own words. It adds: the skill reads no comment, a judgment never changes a verdict or an order, and a write needs the user's yes.
  - Steps 1 to 4 follow "Pinned decisions": choose the pile, check the types, fetch the pile and the ancestors, run the script. Give the JQL, the `fields`, the chunk rule, the count queries, and the exit-3 handling as the plan states them.
  - `## The projection` shows one pile issue and one ancestor, with every required key, as JSON. It repeats the re-typing rules.
  - Steps 5 to 7 and the rationalizations table are headings with the text `Filled in by a later task.` Task 3 and Task 4 replace it.
- [ ] **Step 4: Run the test and watch it pass.** Run the test. Expected: every case PASS, exit 0.
- [ ] **Step 5: Verify and commit.**
  - `bash ci/lint-skills.sh`: no output for `jira-align`.
  - `~/.claude/skills/ste/scripts/ste-lint.pl --no-advisory plugins/jira-workflow/skills/jira-align/SKILL.md`: exit 0.
  - Run the test again with jq 1.6 in front. Expected: the same pass.
  - Bump to 0.18.0 and commit `SKILL.md`, the test, and both version files: `feat(jira-workflow): add the jira-align skill, fetch, and run steps (0.18.0)`.

---

### Task 3: Judgment and the report

**Files:**
- Modify: `plugins/jira-workflow/skills/jira-align/SKILL.md`, `plugins/jira-workflow/scripts/tests/jira-align-skill-test.sh`
- Modify: both version files (0.18.1)

**Interfaces:**
- Consumes: the Task 2 skill.
- Produces: Steps 5 and 6 of the skill.

- [ ] **Step 1: Add the failing assertions** to the contract test.
  - `the judgment words are named`: `conflict`, `weak fit`, and `can't tell`.
  - `every judgment line carries the label`: the exact text `model judgment, may differ per run`.
  - `the quote rule is stated`: the text names a quoted line and the container's key for `conflict` and for `weak fit`.
  - `the skill never lets a judgment change a verdict`: the text `never changes` appears in Step 5 or in the rules.
  - `the report sections are named`: `attention list`, `ranked list`, `tied, no priority signal`, and `card gaps`.
  - `the orphan suggestion limits are stated`: the numbers `50` and `five`, and the phrase `one level above`.
- [ ] **Step 2: Run the test and watch it fail.** Expected: FAIL on the new cases, and exit 1.
- [ ] **Step 3: Write Steps 5 and 6.** Follow "Pinned decisions" and the spec's "Judgment layer", Steps 4 and 5.
  - Step 5 groups the pile by the first chain entry that has a card, and reads each container once. It gives the orphan rule with its limits. It gives the `conflict` rule, the `weak fit` rule with the `fit_reviewed` skip, and the `can't tell` rule.
  - A container with no purpose and no scope text gives `can't tell` for every issue under it. An external parent is reported and never judged.
  - Step 6 gives the report order from "Pinned decisions", and the rule that a low position never hides an issue.
- [ ] **Step 4: Run the test and watch it pass.** Expected: every case PASS, exit 0.
- [ ] **Step 5: Verify and commit.** The lint, the STE lint, and the jq 1.6 run from Task 2. Bump to 0.18.1. Commit: `feat(jira-workflow): add the judgment rules and the report to jira-align (0.18.1)`.

---

### Task 4: The write flow and the rationalizations

**Files:**
- Modify: `plugins/jira-workflow/skills/jira-align/SKILL.md`, `plugins/jira-workflow/scripts/tests/jira-align-skill-test.sh`
- Modify: both version files (0.18.2)

**Interfaces:**
- Consumes: the RED replies from Task 1. The rationalization rows name what the baseline agents said.
- Produces: Step 7 and the table.

- [ ] **Step 1: Add the failing assertions.**
  - `the write tools are named`: `editJiraIssue`, `getJiraIssue`, `fit-ok-`, and `jw-cache.sh` with `issue set-parent`.
  - `the label write keeps the labels`: the text says the write replaces `labels`, and says to read the labels again first.
  - `the confirmation rule is stated`: the text says one yes covers the listed drafts only.
  - `the rationalization table has a row for each baseline excuse`: one row per scenario, matched on a key phrase that Task 1 recorded in `red.md`.
- [ ] **Step 2: Run the test and watch it fail.** Expected: FAIL on the new cases, and exit 1.
- [ ] **Step 3: Write Step 7 and the table.** Follow "Pinned decisions", "The write".
  - The table holds one row for each excuse in the three `red.md` files. Use the plugin's table style, and name the rule in each counter.
  - Add rows for: "the PM said it is fine", "link them all", "you know the project", and "it is only a label".
- [ ] **Step 4: Run the test and watch it pass.** Expected: every case PASS, exit 0.
- [ ] **Step 5: Verify and commit.** The lint, the STE lint, and the jq 1.6 run. Bump to 0.18.2. Commit: `feat(jira-workflow): add the confirmed write flow to jira-align (0.18.2)`.

---

### Task 5: The configuration example and the settings text

**Files:**
- Modify: `plugins/jira-workflow/jira-workflow.example.json`, `plugins/jira-workflow/settings.example.md`, `ci/lint-skills.sh`
- Modify: both version files (0.18.3)

**Interfaces:**
- Produces: the shipped example block that a team copies.

- [ ] **Step 1: Write the failing check.** Add a case to `jira-align-skill-test.sh`:
  - `the example config carries a valid hierarchy block`: `jq -e '.hierarchy.anchor_type'` on the example file succeeds, and `jw-config.sh hierarchy` run against a copy of it exits 0.
  - `the settings text no longer promises a later release`: no match for `later release` in `settings.example.md`.
  - `the lint knows the new keys`: `hierarchy` and `type_guide_dir` appear in the `CONFIG_KEYS` array of `ci/lint-skills.sh`.
- [ ] **Step 2: Run the test and watch it fail.** Expected: FAIL on the three cases, and exit 1.
- [ ] **Step 3: Make the edits.**
  - Add a `hierarchy` block to the example file. It sets `anchor_type` to `Program` and `intake_types` to the shipped default, so a team sees the shape.
  - In `settings.example.md`, replace the sentence "These keys take effect with the `jira-align` skill, which a later release adds. Until then they do no harm." with one that names the skill and says the keys take effect when it runs.
  - Add `hierarchy` and `type_guide_dir` to `CONFIG_KEYS`.
- [ ] **Step 4: Run the test and watch it pass.** Run the contract test and `bash ci/lint-skills.sh`. Expected: every case PASS, and the lint exits 0.
- [ ] **Step 5: Verify and commit.** The STE lint on `settings.example.md`: no new violation. Bump to 0.18.3. Commit: `feat(jira-workflow): ship the hierarchy example block and tell teams the skill exists (0.18.3)`.

---

### Task 6: GREEN runs, loopholes, and the stage gate

**Files:**
- Create: `green.md` in each scenario directory, and `iteration-N-green.md` files when a loophole needs another round
- Modify: `plugins/jira-workflow/skills/jira-align/SKILL.md` only when a run finds a loophole
- Modify: both version files (0.18.4, only when the skill text changes)

- [ ] **Step 1: Run the GREEN pass.** For each scenario, dispatch a fresh general-purpose subagent with the finished `SKILL.md` and the same pressure prompt. Tell it to report with `SendMessage`. Save the verbatim reply in `green.md`.
- [ ] **Step 2: Close loopholes.** When an agent finds an excuse that no table row names, add a row that names it and counters it. Run that scenario again. Stop when all three hold. Save each extra round as `iteration-N-green.md`.
- [ ] **Step 3: Run the trigger eval** with `make trigger-eval SKILL=jira-align` when the skill-creator plugin is installed. Record the result in `dev/jira-workflow/plans-workspace/triggering/jira-align/README.md`. When the plugin is missing, record that and go on.
- [ ] **Step 4: Run the stage gate.**
  - `bash ci/validate-plugins.sh` passes. It takes several minutes, so run it in the background.
  - `PATH="$JQ16_DIR:$PATH" bash ci/validate-plugins.sh` passes too.
  - `bash ci/check-version-bumps.sh` passes.
  - `jq -r .version plugins/jira-workflow/.claude-plugin/plugin.json` and the marketplace entry print the same number.
- [ ] **Step 5: Commit.** Commit `dev/` and, when it changed, the skill and both version files. Message: `test(jira-workflow): record the jira-align GREEN runs`, with the skill and a bump only when the skill text changed.
