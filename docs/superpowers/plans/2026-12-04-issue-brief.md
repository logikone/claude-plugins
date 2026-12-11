# issue_brief Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add the `issue_brief` mod tool. One call returns the facts of one Jira issue in under 3 KB and saves the raw reply to disk.

**Architecture:** The tool reads the issue once. The project comes from the key, so the tool asks `jw-dor.sh fields <project>` for the field list: the built-ins plus every cached custom field id of the project, across all issue types. When the cache holds no ids, that script prints `["*all"]`, and the tool requests the built-ins only. After the read, `jw-resolve.sh <project> <type>` gives the roles for the type of the reply. A pure formatter turns the reply into the brief. The reply is the `Raw:` file, so `jw-dor.sh check` reads it as is.

**Tech Stack:** TypeScript (Bun test through `claude-code/testing`), the mod libraries in `plugins/jira-workflow/hooks/lib/`, and the helper script `jw-resolve.sh`.

**Spec:** `docs/superpowers/specs/2026-11-20-issue-brief-design.md`

## Global Constraints

- The tool never writes to Jira, never caches across calls, and never ranks or judges (spec, Non-goals; ADR 0004).
- Every field has three states: a value, `not set` (Jira returned the field with no value), and `not fetched (<reason>)` (the tool could not read it). The tool never matches a field by name (spec, Anti-goals).
- A typical brief is under 3 KB. `description` defaults to `cut`: the first 1,500 characters. Comments are opt-in through `include: ["comments"]`: the last 3, each cut at 500 characters.
- `TOOL_PACE_MS` is 6000. One brief makes one read and a few script calls.
- Both Atlassian connectors work (V2 first, V1 as fallback). A V2 `getJiraIssue` that names `fields` takes `fieldsByKeys: true`, and `translate` in `jira.ts` already adds it.
- The brief ends with `Acceptance criteria:` and then `Raw: <path>`.
- A connector failure is an `isError` result with its reason. A cold field cache gives a brief of the built-ins, and the custom fields read `not fetched (role not cached; run jira-setup)`.
- Bump `jira-workflow` in `plugin.json` and `marketplace.json` together: 0.31.0 in PR A (a new tool), 0.31.1 in PR B.
- Write prose in Simplified Technical English. Keep AI attribution out of files and commits.

## Review Focus

- A V2 issue that omits an unset custom field: the brief says `not set` only when the role of this type is cached, its id was requested, and the issue lacks the field. It never says `not set` for a field it did not request.
- A cached id that belongs to another issue type of the project: the brief reads only the role that `jw-resolve.sh` gives for this type, and ignores the other ids.
- A description in ADF (a JSON document, not a string): the brief prints plain text through `plain()` from `text.ts`.
- An issue with no links, no subtasks, no parent, or no assignee: each prints as `none` or `unassigned`, never as a blank or `undefined`.
- A sprint field with a long history: the brief shows active and future sprints and the count of closed ones, so it stays bounded and hides no state.
- A description over 1,500 characters: the cut is marked with the count of the characters left out.
- A raw file that holds Jira text: it sits in a 0700 directory, one file per key, and a call deletes files older than 24 hours.
- A key with no hyphen, or a key that Jira does not find: an `isError` result that names the key.

---

## Delivery

Two regular PRs, babysat in turn.

- **PR A, Tasks 1 to 3:** the tool, its registration on both hosts, and the tests. No skill uses the tool, so a merge changes nothing for users. Bump `jira-workflow` to 0.31.0 in this PR.
- **PR B, Task 4:** the skill changes, the lint check, the docs, and the discipline scenario. Open it after PR A is merged, and merge it only after `smoke-mod.sh` passes against a live project. Bump `jira-workflow` to 0.31.1 in this PR.

## File Structure

- Create `plugins/jira-workflow/hooks/lib/brief.ts`: `BRIEF_SPEC`, the pure `formatBrief`, and `issueBriefTool`. One file, about 250 lines, like `chain.ts`.
- Create `plugins/jira-workflow/hooks/lib/brief.test.ts`: tests for both parts.
- Modify `plugins/jira-workflow/hooks/register.ts`: register the tool.
- Modify `plugins/jira-workflow/server/protocol.bun.ts`, `dev/jira-workflow/smoke-hosts.py`: add the tool name (Codex host).
- Modify five skills, `references/atlassian-connector.md`, `references/conventions.md`, `references/codex-data-bridge.md`, `README.md`, `CLAUDE.md`, and the two manifests.

### Task 1: The pure brief formatter

**Files:**
- Create: `plugins/jira-workflow/hooks/lib/brief.ts`
- Test: `plugins/jira-workflow/hooks/lib/brief.test.ts`

**Interfaces:**
- Consumes: `plain(description: unknown): string` from `./text`.
- Produces:
  - `type Roles = { points: { id: string; name?: string } | null | 'unresolved'; sprint: { id: string } | null | 'unresolved' }`. `null` is a confirmed absence in the cache. `'unresolved'` is a cache miss.
  - `type BriefOptions = { description: 'cut' | 'full' | 'none'; comments: boolean; subtasks: boolean }`.
  - `formatBrief(node: { key: string; fields: Record<string, unknown> }, roles: Roles, sections: { acceptance: string | undefined }, rawPath: string, options: BriefOptions): string`. A role that is `'unresolved'` prints `not fetched (role not cached; run jira-setup)`.

- [ ] **Step 1: Write the failing tests** in `brief.test.ts`, with one test per line below. Each test builds the node by hand and asserts on `formatBrief` output.
  - `the first line carries the key, type, summary, and status` — asserts `lines[0]` is `DEMO-12 Story "Fix routing" [In Progress]`.
  - `points print as a value, as not set, or as not fetched` — three cases: a cached role with a value (`Points: 5`), a cached role the issue omits (`Points: not set`), and `'unresolved'` (`Points: not fetched (role not cached; run jira-setup)`).
  - `a role that is unresolved prints not fetched for points and sprint` — both roles `'unresolved'`; asserts both lines.
  - `an ADF description prints as plain text, cut at 1500 characters with the count left out` — a 1,600-character description; asserts the cut note `(cut; the issue holds 100 more characters)`.
  - `description none prints no description block; full prints all of it`.
  - `the sprint line shows only active and future sprints, one per line as "Sprint: Sprint 42 [active]", and counts the closed ones left out` — a history of one active, one future, and three closed sprints; asserts two sprint lines and `Sprint: 3 closed sprints not shown`. An issue with no sprint prints `Sprint: none`.
  - `links print one per line as "blocks DEMO-9 "summary" [Done]" and none prints "Links: none"`.
  - `comments appear only when asked, the last 3, each cut at 500 characters`.
  - `the last two lines are the acceptance criteria and the raw path` — covers both `not in the description` and a real section text.
  - `a typical brief is under 3000 characters` — a full node with every field, two links, two subtasks.

- [ ] **Step 2: Run to verify red.** Run `cd plugins/jira-workflow && bun test hooks/lib/brief.test.ts`. Expected: FAIL, `formatBrief` is not exported.

- [ ] **Step 3: Implement `formatBrief` and the types** in `brief.ts`. Print blocks in this fixed order: first line, `Priority`, `Assignee`, `Parent`, `Labels`, `Due`, `Points`, `Sprint` (one line per active or future sprint, then the closed count), `Links`, `Subtasks` (when asked), `Description`, `Comments` (when asked), `Acceptance criteria:`, `Raw:`. Read `priority.name`, the sprint entries (`name`, `state`), `assignee.displayName`, `parent.key`, `duedate`, `issuelinks[]` (type `outward` or `inward` name, the linked key, summary, and status), `subtasks[]`, and `comment.comments[]` from the node. For a custom field, read `node.fields[roleId]` and fall back to `node.fields.customFields` by label for the V2 dialect.

- [ ] **Step 4: Run to verify green.** Same command. Expected: all tests in `brief.test.ts` PASS.

- [ ] **Step 5: Commit.** `git add plugins/jira-workflow/hooks/lib/brief.ts plugins/jira-workflow/hooks/lib/brief.test.ts && git commit -m "feat(jira-workflow): add the pure issue brief formatter"`

### Task 2: The `issue_brief` tool

**Files:**
- Modify: `plugins/jira-workflow/hooks/lib/brief.ts`
- Test: `plugins/jira-workflow/hooks/lib/brief.test.ts`

**Interfaces:**
- Consumes: `formatBrief`, `Roles`, `BriefOptions` (Task 1); `jira`, `Net`, `ConnectorError` from `./jira`; `resolveCloudId` from `./cache`; `runScript`, `Ctx` from `./script`; `Answer` from `./tools`.
- Produces:
  - `BRIEF_SPEC: ToolSpec`, named `issue_brief`, `isDeferred: false`, with the input table of the spec (`key` required; `include` array of `comments` or `subtasks`; `description` one of `cut`, `full`, `none`).
  - `issueBriefTool($: Ctx, input: Record<string, unknown>, net: Net): Promise<Answer>`.

- [ ] **Step 0: Observe the real shapes.** Call `getJiraIssue` once on each connector that this session has connected (V2 first, then V1 if present) for one real issue that has a link, a subtask, a comment, and a sprint history. Name the fields the tool will request. Read the replies only to learn the shape of `issuelinks`, `subtasks`, `comment`, the sprint entries, and `fields.customFields`. Do not save a reply in the repo, and do not paste Jira text into a test, a fixture, a commit, or a PR. If no live connector is available, stop and tell the owner. A dialect that is not connected is not observed: its fixture carries the mark `UNVERIFIED`, with the note "shape assumed equal to the standard Jira REST shape". V1 stops working on 2027-03-01, so a missing V1 observation does not block the work.
- [ ] **Step 1: Write the failing tests** with `world()` from `jira-world.ts`. The fixtures hold invented keys, names, and text in exactly the shapes of Step 0. A comment above each fixture says "shape observed on <date>, data invented". Add two handlers to the fake process through new `Opts` fields: `dorFields?: Run` for `jw-dor.sh fields` (default: the built-ins plus `customfield_10016` and `customfield_10020`) and `resolve?: Run` for `jw-resolve.sh` (default: points and sprint roles cached). Tests:
  - `one read: the request names the fields that jw-dor.sh fields printed` — asserts `seen.mcp` holds one `getJiraIssue` call with exactly those `fields`.
  - `a cold cache prints *all, and the tool requests the built-ins only` — `dorFields` stdout `["*all"]`; asserts the request holds no `*all` and no custom id, and the brief reads `Points: not fetched (role not cached; run jira-setup)`.
  - `the raw reply is saved as <tmp>/jw-brief/<KEY>.json and the brief names its path` — asserts the file exists in `files`, its content is the reply text (so `jw-dor.sh check` takes it as is), and the last line is `Raw: <path>`.
  - `a second call for the same key overwrites the file, and a call for another key adds a file` — asserts the count of files in the directory.
  - `a call removes files older than 24 hours from the directory and keeps fresh ones` — one file with an old mtime in the fake file system, one fresh; asserts the old one is gone.
  - `the directory is made with mode 0700` — asserts the `mkdir -p -m 700` argv.
  - `jw-resolve.sh receives the project of the key and the type of the reply`.
  - `a cached id of another issue type is ignored` — the reply holds a value under that id, and `jw-resolve.sh` gives another id for this type.
  - `a brief with comments and subtasks still makes exactly one connector call` — run with `comments: true` and `subtasks: true`; asserts `seen.mcp` holds one call in total, so the tool pays the `TOOL_PACE_MS` pace at most once and stays inside the 10-second hook limit. A later change that reads comments or subtasks with a second call fails this test.
  - `a failed read is an isError result that names the key`.
  - `a key with no hyphen is an isError result`.
  - `both dialects give the same brief` — run once with `connector: 'v1'` and once with `'v2'`, with the V2 reply carrying `fields.customFields` by label and omitting an unset field.
  - `description none keeps the brief free of description text`.

- [ ] **Step 2: Run to verify red.** Same command. Expected: FAIL, `issueBriefTool` is not exported.

- [ ] **Step 3: Implement `issueBriefTool`.** Order: validate `key`; `resolveCloudId`; run `jw-dor.sh fields <project>` and parse the array, replacing `["*all"]` with the built-ins list (`summary`, `description`, `status`, `issuetype`, `assignee`, `parent`, plus `priority`, `labels`, `duedate`, `issuelinks`, `subtasks`, and `comment` when asked); one read with `jira($, 'getJiraIssue', { cloudId, issueIdOrKey: key, fields }, net)`; read the type from the node; run `jw-resolve.sh <project> <type> --no-epic` and parse its JSON into `Roles`; find the acceptance criteria with `acceptanceOf(plain(description))`, a pure function that applies the label rule of `jw-dor.jq` (`jw-sections.sh` parses hierarchy sections and has no acceptance key); make the directory `${TMPDIR:-/tmp}/jw-brief` with `mkdir -p -m 700`, delete the files in it that are older than 24 hours (`find <dir> -type f -mmin +1440 -delete`), and save the reply text with `$.fs.write` as `<dir>/<KEY>.json`; return `formatBrief(...)`. Map a failure to `{ text, isError: true }` with the key in the message.

- [ ] **Step 4: Run to verify green.** Same command. Expected: PASS for the whole file.

- [ ] **Step 5: Commit.** `git commit -am "feat(jira-workflow): add the issue_brief tool"` (stage `brief.ts`, `brief.test.ts`, and the `jira-world.ts` change).

### Task 3: Register the tool on both hosts

**Files:**
- Modify: `plugins/jira-workflow/hooks/register.ts`, `plugins/jira-workflow/server/protocol.bun.ts:13` (the `names` array) and its call table near line 133, `dev/jira-workflow/smoke-hosts.py:19`, `plugins/jira-workflow/README.md:274`, `CLAUDE.md`, `references/codex-data-bridge.md`, `references/hosts.md`, `plugin.json`, `.claude-plugin/marketplace.json`.
- Test: `plugins/jira-workflow/server/protocol.bun.ts` (a `bun test` file), `plugins/jira-workflow/hooks/lib/tools.test.ts`.

**Interfaces:**
- Consumes: `BRIEF_SPEC`, `issueBriefTool` (Task 2).
- Produces: the tool `mcp__jira-workflow__issue_brief`.

- [ ] **Step 1: Write the failing test.** In `protocol.bun.ts`, add `'issue_brief'` to `names` and one row to the call table: `['issue_brief', { key: 'PROJ-10' }, 'Raw:']`. In `tools.test.ts`, assert that the registered tool list holds seven names, `issue_brief` among them.

- [ ] **Step 2: Run to verify red.** Run `cd plugins/jira-workflow && bun test hooks/lib/tools.test.ts server/protocol.bun.ts`. Expected: FAIL, the tool is not registered.

- [ ] **Step 3: Register.** In `register.ts`, add `BRIEF_SPEC` to the `registerTools` list and one `on('tool.call', { tool: 'mcp__jira-workflow__issue_brief' }, …)` block that mirrors the `chain_context` block. Add the name to `smoke-hosts.py`.

- [ ] **Step 4: Run to verify green.** Same command, then `bash ci/gate.sh` from the repo root. Expected: every stage PASS (`mods` prints NOT RUN when the `claude` CLI is missing).

- [ ] **Step 4b: Check that the `Raw:` path resolves on Codex.** `review_fetch` makes its directory with `mktemp -d` through `$.process.run` (`review-fetch.ts:92`), and the plan uses `${TMPDIR:-/tmp}/jw-brief`. Run a real `issue_brief` call through the Codex bridge (`server/bridge.ts`) in `smoke-hosts.py` and assert that the file at the `Raw:` path exists when the shell reads it. If it does not, make the directory the same way as `review_fetch` and re-run Task 2's path tests with that base.

- [ ] **Step 5: Change the docs, bump the version, and open PR A.** Change "six" to "seven" and add the name to the tool list in `README.md` (line 274), `CLAUDE.md` (the two lines that say "six tools"), `references/codex-data-bridge.md`, and `references/hosts.md`. Set `jira-workflow` to 0.31.0 in `plugin.json` and `marketplace.json`, and run `bash ci/gate.sh`. Commit with `git commit -am "feat(jira-workflow): register issue_brief on both hosts"`. Open a regular PR for Tasks 1 to 3 and watch it until it merges.

### Task 4: Skills, docs, and the release

**Files:**
- Modify: `plugins/jira-workflow/skills/{jira-start,jira-quality,jira-work,jira-done,jira-sprint}/SKILL.md`, `references/atlassian-connector.md`, `references/conventions.md`, `plugin.json`, `.claude-plugin/marketplace.json`.
- Create: a fixture pair under `ci/lint-skills.test/fixtures/` and one discipline scenario at `dev/jira-workflow/plans-workspace/discipline/jira-start/`.
- Modify: `ci/lint-skills.sh`, `ci/test/lint-skills-test.sh`.
- Test: `ci/test/lint-skills-test.sh`, `ci/lint-skills.sh`, and `ci/gate.sh`.

**Interfaces:**
- Consumes: the tool `mcp__jira-workflow__issue_brief` (Task 3).
- Produces: skills that call it, and docs that name it.

- [ ] **Step 1: Write the lint check first.** In `ci/test/lint-skills-test.sh`, add two fixtures and their assertions, in the style of the existing ones: a skill that lists `mcp__jira-workflow__issue_brief` in `allowed-tools` and also holds a `getJiraIssue` line outside the fallback sentence must fail with a diagnostic that names the line; the same skill with `getJiraIssue` only inside a line that says `issue_brief is missing from the tool list` must pass. Add a fourth assertion: a skill that lists the tool and tells the model to `cat` or `Read` a `Raw` path must fail with a diagnostic that names the line. Add a third assertion: each of `jira-start`, `jira-quality`, `jira-work`, `jira-done`, and `jira-sprint` in `plugins/jira-workflow/skills/` must list `mcp__jira-workflow__issue_brief`, so the real tree fails now. Run `bash ci/test/lint-skills-test.sh`. Expected: FAIL (the check does not exist yet). Then implement the check in `ci/lint-skills.sh` (about 15 lines) and re-run. Expected: the fixture assertions PASS and the real-tree assertion still FAILS until Step 2.
- [ ] **Step 2: Replace the `getJiraIssue` steps.** Add `mcp__jira-workflow__issue_brief` to the `allowed-tools` of the five skills. In each skill, replace a step that reads an issue for its facts with a call to `issue_brief`. `jira-sprint` Step 2 reads the `Sprint:` lines of the brief for its membership check, since they carry the state. A step that needs the raw shape (`jira-quality` and `jira-start` pass the issue to `jw-dor.sh check`) reads the `Raw:` file: `bash "${JW_ROOT}/scripts/jw-dor.sh" check <Raw path>`. Each skill says to call `issue_brief` and to report a tool error to the user, with no retry through the raw read. A raw `getJiraIssue` is allowed only when `issue_brief` is missing from the tool list, and then only with `fields` set. A call for `*all` is never allowed. Each skill also says: "Pass the `Raw:` path to a script. Never read the file into the conversation."

- [ ] **Step 2b: Add the manual scenario.** Add `issue-brief.md` to `dev/jira-workflow/plans-workspace/discipline/jira-start/` in the format of its neighbors. The scenario starts `jira-start` on a real key. It passes only when the transcript holds an `issue_brief` call and no `getJiraIssue` call. Run it once with `make discipline-test SKILL=jira-start` before the release, and record the result in `escalation-log.md` if it fails.
- [ ] **Step 3: Document the tool.** Add a short `issue_brief` section to `atlassian-connector.md` and `conventions.md` (three states of a field, the `Raw:` file, opt-in comments, no cache).

- [ ] **Step 4: Bump the version.** `plugin.json` and the `jira-workflow` entry of `marketplace.json` to `0.31.1`.

- [ ] **Step 5: Run the gate.** `bash ci/gate.sh`. Expected: `validate`, `selftests` (the real-tree lint assertion now passes), `mods`, and `versions` PASS. Then run `bash dev/jira-workflow/smoke-mod.sh <PROJECT>` against a real project, as `CLAUDE.md` requires before a release, and add `issue_brief` to the checks of that script (a call for a real key prints a first line and a `Raw:` line).

- [ ] **Step 6: Commit and open the PR.** `git commit -m "feat(jira-workflow): use issue_brief in the issue-reading skills"`. Open a regular PR and watch it, as the repo rules require.

## Self-review

- **Spec coverage:** input table (Task 2), output order and `Raw:` (Tasks 1, 2), one read through `jw-dor.sh fields` (Task 2, an owner change from the spec's two reads), failure rules (Task 2), skills and docs (Task 4), version bump (Task 4), the owner's decisions (opt-in comments in Task 1, no cache in Task 2, no guard anywhere). The open builder questions are decided here: the reply is the raw file, so `jw-dor.sh` reads it with no `jq` step, and links print as `blocks DEMO-9 "summary" [Done]`.
- **Types:** `Roles`, `BriefOptions`, and `formatBrief` are defined in Task 1 and used with the same names in Task 2. `issueBriefTool` and `BRIEF_SPEC` are defined in Task 2 and used in Task 3.
- **Open risk:** the V2 shape of `issuelinks`, `subtasks`, `comment`, and sprint entries is not in a fixture today. Task 2 Step 0 observes it on a live connector, and the fixtures use invented data in that shape. A real reply never enters the repo.
