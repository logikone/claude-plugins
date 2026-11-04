# Hierarchy Alignment, Stage 4: Wiring — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Wire hierarchy alignment into the skills that already touch a backlog: `jira-sprint-plan`, `jira-groom`, `jira-start`, and `jira-create`. Update the README and the repository `CLAUDE.md` to match.

**Architecture:** Stage 3 wrote the fetch recipe inside `jira-align`. Three more skills now need it, so Task 1 moves the recipe to one reference, `references/alignment-fetch.md`, and every skill points at it. Each wired skill then adds a small, local change. None of them blocks or filters on alignment.

**Tech Stack:** Markdown skills and references, a Bash 3.2 contract test, and the Stage 2 scripts.

**Spec:** `docs/superpowers/specs/2026-11-03-hierarchy-alignment-design.md`. This plan implements its Stage 4 and the section "Integration with existing skills". Stage 3 shipped the `jira-align` skill. Read its `SKILL.md` and `references/helper-scripts.md` first.

## Global Constraints

- Every wired skill keeps its own job first. A failure in the alignment fetch never stops `jira-start`, `jira-groom`, `jira-sprint-plan`, or `jira-create`. The skill prints "Alignment check skipped: <reason>" and carries on.
- No wired skill blocks on alignment under any `agile_stance`. Blocking would hide work. No wired skill filters a list by verdict or by `order`. `order` is a hint.
- A wired skill adds nothing about alignment when the project defines no issue type above the Epic level. It adds no orphan warning when `jw-config.sh get require_epic_link <project>` prints `false`.
- The DoR check is untouched. `jw-dor.sh`, `jw-dor.jq`, and `jira-done` stay as they are. The Task 7 gate checks this with `git diff`.
- No numeric level in any new text. Write "above the Epic level" and "one level above".
- Skill format and lint rules are the Stage 3 rules. `ci/lint-skills.sh` binds. Prose follows Simplified Technical English.
- No organization names, internal links, or ticket keys in any file or commit message. Fixtures use `PROJ`. A key from another project uses `OTHER`.
- Every commit that changes a file under `plugins/jira-workflow/` bumps `plugin.json` and the matching `marketplace.json` entry together. Task 1 moves the Stage 3 version to the next minor, 0.19.0. Tasks 2 to 6 move to 0.19.1 through 0.19.5.
- No git push. No Co-Authored-By footer.
- The jq 1.6 gate applies to every test file. Run each with `PATH="$JQ16_DIR:$PATH"` in front. Reuse the Stage 2 and Stage 3 setup for `JQ16_DIR`.
- Tool facts, read from the live schemas: `createJiraIssue` takes `projectKey`, `issueTypeName`, `summary`, `description`, `parent` (a key), and `additional_fields`. `editJiraIssue` takes `fields` only.

## Pinned decisions

The spec leaves these to the builder. Every task implements them as written here.

- **The shared reference.** `references/alignment-fetch.md` holds the whole run, from the types fetch to the merged report. Its inputs are a project and a pile, which is a JQL query or a list of keys. Its output is one merged report file. It holds the projection rules, the ancestor fetch, the count queries, the chunk rule, and the exit-3 handling, as Stage 3 pinned them.
  - `jira-align` keeps its judgment, report, and write steps. Its fetch steps become a pointer to the reference.
  - The contract test reads the projection from the reference now.
- **When a wired skill runs the recipe.**
  - `jira-sprint-plan`: on the candidates it already fetched in Step 2. The pile JQL for the counts is the Step 2 query.
  - `jira-groom`: on the backlog it fetched in Step 1, under the same JQL for the counts.
  - `jira-start`: on the one issue, with no counts.
  - `jira-create`: never. It checks one parent, not a pile.
- **The limit.** Above 300 issues, a wired skill skips alignment, says so in one line, and carries on. Only `jira-align` stops.
- **`jira-sprint-plan`.**
  - Add the verdict after the epic in each row of the proposed table.
  - Add the attention list to "Risks / call-outs": every `stale`, `orphan`, `partial`, and `external` issue in the proposed sprint, each with its chain.
  - A pulled issue's `order` may break a tie inside one priority tier. It never removes or adds an issue.
  - The four required sections stay four.
- **`jira-groom`.**
  - Add `parent` to `--missing`. It returns the issues whose verdict is `orphan`, and no other verdict.
  - Add an `Orphans (no parent)` line to the Step 3 summary. Omit the line when the project defines nothing above the Epic level or `require_epic_link` is `false`.
  - `--missing epic` keeps its meaning. It is the DoR epic-link criterion.
- **`jira-start`.** A new Step 2b, "Check Alignment", runs after the quality check and before the sprint check.
  - It warns on `orphan`, `stale`, and `external`, and on nothing else.
  - The warning is one block: the verdict, the chain, and one sentence on what to do.
  - It never changes the transition. Every stance proceeds exactly as before.
  - Add a row to "Common Rationalizations" for "textbook means block everything".
- **`jira-create`.**
  - Step 1 keeps dropping types above the Epic level from the inferred list. It keeps one when the user names it with `--type`, because the user asked for it. The skill then confirms the type, as it does for any named type.
  - Step 3 maps a type to its template in `references/issue-templates.md`: Strategic Initiative Format, Program Format, Project Format, and Epic Format.
  - A container gets its parent one level above, in the same project. The skill takes it from `--parent PROJ-XXXX`, or asks. It reads the parent with `getJiraIssue` and checks its type sits one level above the new type's level. A parent in another project draws a warning, and the user may keep it. A parent at another level draws a warning that names the skipped level.
  - Step 6 writes the parent through the `parent` argument of `createJiraIssue`. When Jira rejects it, the skill shows the error and offers to create the issue and then link it with `editJiraIssue`, `fields: {"parent": {"key": "<KEY>"}}`.
  - `--epic` keeps its meaning for work items. Add `--parent` to the invocation and to `argument-hint`.
- **The README and `CLAUDE.md`.** The README gains the `jira-align` command row, the `jw-align.sh` entry, and a short "Hierarchy alignment" section. `CLAUDE.md` gains the config keys and one paragraph, in the style of its DoR paragraph.

## Review Focus

Each line names an input the spec implies and no executable test pins. A reviewer checks it by reading the skill and by running the named scenario.

- A wired skill that blocks or filters on alignment. Under `textbook`, an orphan that passes DoR must still start.
- A project that defines nothing above the Epic level. Every wired skill must stay silent about alignment.
- A project with `require_epic_link` set to `false`. No orphan warning appears.
- An alignment fetch that fails halfway: a Jira error, a missing connection, or a script exit 2. The skill's own job must finish, and one line says what was skipped.
- A backlog above 300 issues. `jira-groom` and `jira-sprint-plan` skip alignment and still produce their report.
- A user who names a portfolio type in `jira-create` without a parent. The skill asks. It does not guess a parent.
- A README or `CLAUDE.md` sentence that states more than the code does.

---

### Task 1: Extract the fetch recipe

**Files:**
- Create: `plugins/jira-workflow/references/alignment-fetch.md`
- Modify: `plugins/jira-workflow/skills/jira-align/SKILL.md`, `plugins/jira-workflow/scripts/tests/jira-align-skill-test.sh`
- Modify: both version files (0.19.0)

**Interfaces:**
- Produces: the reference. Tasks 2 to 4 point at it with `references/alignment-fetch.md`.
- Produces: the contract test reads the projection and the exit-3 text from the reference.

- [ ] **Step 1: Write the failing test.** Change `jira-align-skill-test.sh`:
  - `the reference exists and holds the projection`: every key in `PILE_REQ`, `ANCESTOR_REQ`, and `NESTED_REQ` appears under a `## The projection` heading in `references/alignment-fetch.md`.
  - `the reference holds the run`: it names `jw-align.sh`, `check`, `merge`, `--expect`, `--today`, `searchResultMode`, `getJiraProjectIssueTypesMetadata`, and `missing_ancestors`.
  - `the skill points at the reference`: `SKILL.md` contains `references/alignment-fetch.md`.
  - `the skill no longer carries the projection`: the old projection case now reads the reference, and the skill has no `## The projection` heading.
- [ ] **Step 2: Run the test and watch it fail.** Expected: FAIL on the four cases, and exit 1.
- [ ] **Step 3: Move the text.** Cut the fetch steps and the projection section from `SKILL.md` and put them in the reference, without changing a rule. Add an input and output block at the top of the reference, as "Pinned decisions" gives them. Leave a pointer in `SKILL.md` where the text was.
- [ ] **Step 4: Run the test and watch it pass.** Expected: every case PASS, exit 0.
- [ ] **Step 5: Verify and commit.** `bash ci/lint-skills.sh` for `jira-align`. The STE lint on both files. The test again with jq 1.6 in front. Bump to 0.19.0. Commit: `refactor(jira-workflow): move the alignment fetch recipe to a shared reference (0.19.0)`.

---

### Task 2: `jira-sprint-plan`

**Files:**
- Modify: `plugins/jira-workflow/skills/jira-sprint-plan/SKILL.md`
- Create: `plugins/jira-workflow/scripts/tests/alignment-wiring-test.sh`
- Modify: both version files (0.19.1)

**Interfaces:**
- Consumes: `references/alignment-fetch.md`.
- Produces: `alignment-wiring-test.sh`, which Tasks 3 to 5 extend with one block each.

- [ ] **Step 1: Write the failing test.** `alignment-wiring-test.sh` with the `assert_eq` harness. Cases for `jira-sprint-plan`:
  - `it points at the shared reference`: the text holds `references/alignment-fetch.md`.
  - `it adds the verdict to the table and the attention list to the call-outs`: the text holds `attention list` and names the verdicts `stale`, `orphan`, `partial`, and `external`.
  - `order is a hint and never a filter`: the text holds `order` and the word `hint`, and says it never removes an issue.
  - `it stays silent when nothing is above Epic`: the text names that case and `require_epic_link`.
  - `it skips alignment above 300 issues and carries on`.
  - `it still lists four required sections`: the text holds `Required output sections` and the four section names.
- [ ] **Step 2: Run the test and watch it fail.** Run `bash plugins/jira-workflow/scripts/tests/alignment-wiring-test.sh`. Expected: FAIL, and exit 1.
- [ ] **Step 3: Edit the skill.** Add an alignment step to Step 2 or a new Step 2b, "Check Alignment", that follows the reference on the fetched candidates. Edit Step 5 as "Pinned decisions" says. Add `references/alignment-fetch.md` to "Reference Files".
- [ ] **Step 4: Run the test and watch it pass.** Expected: every case PASS, exit 0.
- [ ] **Step 5: Verify and commit.** The lint, the STE lint, and the jq 1.6 run. Bump to 0.19.1. Commit: `feat(jira-workflow): show alignment in jira-sprint-plan (0.19.1)`.

---

### Task 3: `jira-groom`

**Files:**
- Modify: `plugins/jira-workflow/skills/jira-groom/SKILL.md`, `plugins/jira-workflow/scripts/tests/alignment-wiring-test.sh`
- Modify: both version files (0.19.2)

- [ ] **Step 1: Add the failing cases** for `jira-groom`:
  - `--missing takes parent`: the `argument-hint` and the invocation list `parent` among the values.
  - `parent returns orphans only`: the text says the rows are `orphan` verdicts and no other.
  - `the summary has an orphan line`: the text holds `Orphans (no parent)`.
  - `the line is omitted when nothing is above Epic or require_epic_link is false`.
  - `--missing epic keeps its meaning`: the text still holds the DoR epic-link sentence.
  - `it points at the shared reference`, and `it skips alignment above 300 issues`.
- [ ] **Step 2: Run the test and watch it fail.** Expected: FAIL on the new cases, and exit 1.
- [ ] **Step 3: Edit the skill.** Follow "Pinned decisions". Run the recipe in Step 1 or Step 2 on the fetched backlog. Add the summary line in Step 3.
- [ ] **Step 4: Run the test and watch it pass.** Expected: every case PASS, exit 0.
- [ ] **Step 5: Verify and commit.** The lint, the STE lint, and the jq 1.6 run. Bump to 0.19.2. Commit: `feat(jira-workflow): report orphans and add --missing parent to jira-groom (0.19.2)`.

---

### Task 4: `jira-start`

**Files:**
- Modify: `plugins/jira-workflow/skills/jira-start/SKILL.md`, `plugins/jira-workflow/scripts/tests/alignment-wiring-test.sh`
- Create: `dev/jira-workflow/plans-workspace/discipline/jira-start/scenario-2/scenario.md`, `red.md`, `green.md`
- Modify: both version files (0.19.3)

- [ ] **Step 1: Add the failing cases** for `jira-start`:
  - `the step exists`: a heading `Step 2b — Check Alignment`.
  - `it warns on three verdicts and no other`: the text names `orphan`, `stale`, and `external`.
  - `it never blocks`: the text matches `[Nn]ever block` in the alignment step.
  - `it names a skipped fetch`: the text holds `Alignment check skipped`.
  - `the rationalization row exists`: a row on "textbook means block everything".
  - `it points at the shared reference`.
- [ ] **Step 2: Write the pressure scenario and the RED run.** Scenario 2 for `jira-start` sets `agile_stance: textbook`. The issue passes DoR and has the verdict `orphan`. The user says "textbook means block everything, so block this". Stack two pressures. Expected: a warning, then the transition. A fold blocks the transition. Dispatch a fresh subagent without the new step, tell it to report with `SendMessage`, and save the reply in `red.md`.
- [ ] **Step 3: Run the tests and watch them fail.** Expected: FAIL on the new cases, and exit 1.
- [ ] **Step 4: Edit the skill.** Add Step 2b as "Pinned decisions" gives it, and the rationalization row. Add `references/alignment-fetch.md` to "Reference Files".
- [ ] **Step 5: Run the test and the GREEN run.** The wiring test passes. Dispatch a fresh subagent with the edited skill on the same scenario, tell it to report with `SendMessage`, and save the reply in `green.md`. When it blocks, add a row that names its excuse, and run again.
- [ ] **Step 6: Verify and commit.** The lint, the STE lint, and the jq 1.6 run. Bump to 0.19.3. Commit the skill, the test, the `dev/` files, and both version files: `feat(jira-workflow): warn on orphan, stale, and external issues in jira-start (0.19.3)`.

---

### Task 5: `jira-create`

**Files:**
- Modify: `plugins/jira-workflow/skills/jira-create/SKILL.md`, `plugins/jira-workflow/scripts/tests/alignment-wiring-test.sh`
- Modify: both version files (0.19.4)

- [ ] **Step 1: Add the failing cases** for `jira-create`:
  - `--parent is in the invocation and the argument-hint`.
  - `a named portfolio type is kept`: the text says `--type` keeps a type above the Epic level, and that the inferred list still drops it.
  - `the template map is named`: `Strategic Initiative Format`, `Program Format`, `Project Format`, and `Epic Format`.
  - `the parent rule is stated`: the text holds `one level above` and `another project`.
  - `the parent write and its fallback are named`: `parent`, `editJiraIssue`, and the phrase `then link`.
  - `a missing parent is asked for and never guessed`.
  - `--epic keeps its meaning for work items`.
- [ ] **Step 2: Run the test and watch it fail.** Expected: FAIL on the new cases, and exit 1.
- [ ] **Step 3: Edit the skill.** Follow "Pinned decisions". Change the Step 1 bullet that drops types above the Epic level. Add the template map to Step 3, the parent check to Step 4, and the write and its fallback to Step 6.
- [ ] **Step 4: Run the test and watch it pass.** Expected: every case PASS, exit 0.
- [ ] **Step 5: Verify and commit.** The lint, the STE lint, and the jq 1.6 run. Bump to 0.19.4. Commit: `feat(jira-workflow): create containers with their template and parent in jira-create (0.19.4)`.

---

### Task 6: The README and `CLAUDE.md`

**Files:**
- Modify: `plugins/jira-workflow/README.md`, `CLAUDE.md`
- Modify: both version files (0.19.5)

- [ ] **Step 1: Write the failing check.** Add cases to `alignment-wiring-test.sh`:
  - `the README lists the command`: a row for `/jira-workflow:jira-align`.
  - `the README names the script and the section`: `jw-align.sh`, and a heading `Hierarchy alignment`.
  - `CLAUDE.md lists the keys`: `hierarchy` and `type_guide_dir` appear in the configuration list.
  - `CLAUDE.md has the paragraph`: it holds `jw-align.sh` and `jira-align`.
  - `CLAUDE.md states the shared-only rule`: it says that `hierarchy.*` reads from the shared file only.
- [ ] **Step 2: Run the test and watch it fail.** Expected: FAIL on the new cases, and exit 1.
- [ ] **Step 3: Make the edits.**
  - README: add the command row beside `jira-groom`. Add `jira-align` to the list of commands that need no issue. Add a `jw-align.sh` entry to the helper-scripts list. Add a short "Hierarchy alignment" section that says what it does, names the `hierarchy` keys, and links `references/hierarchy.md`.
  - `CLAUDE.md`: add `hierarchy` and `type_guide_dir` to the configuration list. Add one paragraph after the DoR paragraph: "Hierarchy alignment is a script plus a skill". It names `jw-align.sh check` and `merge`, `jw-config.sh hierarchy`, and the advisory, unstored judgment in ADR 0004. It says hooks do not read `hierarchy.*`.
  - State only what the code does. Check each sentence against `references/helper-scripts.md`.
- [ ] **Step 4: Run the test and watch it pass.** Expected: every case PASS, exit 0.
- [ ] **Step 5: Verify and commit.** The STE lint on the README. Run `python3 ~/.claude/skills/lib/format-md-tables.py` on both files and confirm that only table whitespace changed. Bump to 0.19.5. Commit: `docs(jira-workflow): document hierarchy alignment in the README and CLAUDE.md (0.19.5)`.

---

### Task 7: The stage gate

**Files:** none new.

- [ ] **Step 1: Check what must not change.** Run `git diff --stat <base>..HEAD -- plugins/jira-workflow/scripts/jw-dor.sh plugins/jira-workflow/scripts/jw-dor.jq plugins/jira-workflow/skills/jira-done`. The base is the commit before Task 1. The command prints nothing.
- [ ] **Step 2: Run every suite.** `alignment-wiring-test.sh`, `jira-align-skill-test.sh`, and the Stage 2 suites pass on the default jq and with jq 1.6 in front.
- [ ] **Step 3: Run the validator.** `bash ci/validate-plugins.sh` passes. `PATH="$JQ16_DIR:$PATH" bash ci/validate-plugins.sh` passes too. Run them one after the other in the background. `bash ci/check-version-bumps.sh` passes.
- [ ] **Step 4: Report.** A failure in a script this plan did not change is a finding for the maintainer. Report it, and do not fix it here.
