# Mod and Jira Cache, Phase 1 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make a Claude Code mod the only way the plugin fetches Jira data for the hierarchy review. The mod also discovers issue types per project and blocks `createJiraIssue` calls with a type the project lacks. Release 0.22.0.

**Architecture:** A TypeScript mod in `plugins/jira-workflow/hooks/` calls Jira through `$.mcp.call` and writes Jira pages to a work directory. It drives the existing `jw-review.sh` and `jw-cache.sh` scripts through `$.process.run`. The jq scripts keep all rule logic. `jw-cache.sh` stays the only writer of `.jira-workflow.cache.json`. The haiku `jira-review-fetcher` agent goes away.

**Tech Stack:** TypeScript (Claude Code mod API), bash, jq 1.6-compatible filters, `claude plugin test`, `claude plugin validate`.

**Spec:** `docs/superpowers/specs/2026-11-06-mod-and-jira-cache-design.md`. Read its "What the spike proved" section first.

## Global Constraints

- Claude Code 2.1.287 or later. The mod API is early access. Terminal only, because `$.process` works in the terminal only.
- Server name `claude.ai Atlassian`, kept in one constant. Plugin tools are named `mcp__jira-workflow__<tool>`. The Atlassian tools are `mcp__claude_ai_Atlassian__<tool>`.
- `$.fs.read` stops at 4 MiB. An MCP result over about 25,000 tokens arrives as text that starts `Error: result (N characters) exceeds maximum allowed tokens. Output has been saved to <path>.txt`, with `isError` false.
- A tool hook's `result` must be a string or an array of content blocks. Return `[{ type: 'text', text }]`. Never return `{ content, isError }` as the result. `claude plugin test` does not catch this error. Only a live run does.
- A hook has 10 s of its own time (`HookBudget.ms` in `claude-code.d.ts`). A `$` call such as `mcp.call`, `process.run`, or `fs.read` costs none of it. A `$.clock.sleep` costs all of it. Past 10 s the engine drops the hook and runs `next(e)` in its place. A tool that the mod serves then ends in an engine error with no status. Every retry pause therefore draws from a `Pace`: 6,000 ms for one tool call (`TOOL_PACE_MS`) and 500 ms for one guard dispatch (`GUARD_PACE_MS`).
- The mod acts only in a repo whose root holds `.jira-workflow.json`. The root is what `jw-config.sh root` prints. Without a config, `jw-cache.sh path` falls back to `$PWD`, and a cache write would put a file in any directory. In an unconfigured repo the guard passes the call and the tools return an error.
- `jw-cache.sh` is the only writer of `.jira-workflow.cache.json`. The mod writes through it.
- ADR 0004 stays as written. The mod stores no judgment.
- Shell and jq code must run under jq 1.6. macOS BSD `sed` has no `-i` without an argument, so edit files with the Edit tool.
- Prose in docs follows STE. Lint each changed `.md` file with `~/.claude/skills/ste/scripts/ste-lint.pl --no-advisory <file>`.
- Commits stay local. Push only when the owner says "push". No `Co-Authored-By` line.
- Bump `plugin.json` and `marketplace.json` together to 0.22.0 in the last commit of the branch. CI is strict about it.
- Headless smoke runs need `env -u ANTHROPIC_API_KEY`, because that variable disables the claude.ai connectors.
- Test command for the mod: `claude plugin test plugins/jira-workflow`. Shell tests: `bash plugins/jira-workflow/scripts/tests/<name>-test.sh`.

## Plan decisions

These rulings adjust the spec. Each costs little if wrong.

1. **No call budget.** The fetcher runbook capped Jira calls because a model could loop. In code, `paginate` bounds every page loop and the retry cap bounds every call.
2. **No `*all` re-fetch.** The mod holds an inline page in memory, so it writes the page to a file directly. The runbook's second fetch existed only because a model could not copy a page.
3. **The guard learns by refreshing.** A rejected create makes the guard refresh the type list from `getJiraProjectIssueTypesMetadata`. It does not parse the `allowedValues` text, whose format no spec defines.
4. **The CI workflow is unchanged.** CI has no Claude CLI. The gate runs the mod stage on the owner's machine and prints `NOT RUN` where `claude` is missing.
5. **The `.gitignore` note for the mirror moves to phase 2.** Phase 1 creates no mirror.
6. **`jira-create` already reads back by key.** Its read-back step says "Use `getJiraIssue`, never JQL". Phase 1 pins that text with a test and changes nothing else there.
7. **The cache section is `project_types`.** The config key `issue_types` means per-type settings, so the cache must not reuse that name. Each entry keeps `id`, `name`, `subtask`, and `hierarchyLevel`.
8. **The owner dropped the routine row.** `jira-routine` ran the review in a cloud agent, and a cloud agent cannot run the mod. Task 8 removes the row and the claims that name it.
9. **The `report_issue` key stays.** Only the routine row read it. The key, its validation, and its docs stay in place, so an existing config keeps loading. `settings.example.md` says that no skill reads it now. Removing it later is a separate change.
10. **Retry pauses draw from a shared pace.** The owner chose this over reading `next.budget.remainingMs`, because the budget read needs `next` inside `jira()` and the test kit may not fake it. One `Net` (a `Pace` plus retry settings) serves one dispatch. A spent pace turns into a normal `ConnectorError`, and a fetch resumes through `previous`.
11. **The mod acts only in a configured repo.** The owner chose this over a live check with no cache. The plugin installs at user scope, so the guard sees every create in every repo. A cache write in an unconfigured repo would leave an untracked file there. The cost: an unconfigured repo gets no guard until `jira-setup` runs there.
12. **The smoke script grows with the tools.** The owner moved it from Task 10 to Task 4. Tasks 4, 5, and 7 each add their checks and run them live. An engine surprise then shows up before the next task builds on it. Task 8 deletes the fetcher only after the `review_fetch` check passes.
13. **The mod tests use recorded script replies.** The owner chose recorded fixtures with a CI diff over hand-written fakes. A recorder runs the real `jw-review.sh` on canned inputs and writes `hooks/lib/fixtures.ts`. A shell test in the existing CI glob diffs the file against a fresh recording. A change to a script reply then fails CI until someone regenerates the file. If the mod no longer copes, the regenerated file fails the mod tests.
14. **Out of scope:** the unquoted `$CLAUDE_PLUGIN_ROOT` warnings that `claude plugin validate` prints for the existing hooks.

## Review Focus

The spec implies these failure modes. Each has a test in the task that owns the code.

1. A Jira page whose description contains "saved to x.txt" must not be read as a file pointer. The pointer pattern must match the start of the reply. (Task 3)
2. A missing connector must fail loudly with its reason. It must never produce an empty page, an empty type list, or a smaller report. (Tasks 3, 6, 7)
3. The guard must not deny a valid create. A type that differs only by case passes. A guard failure passes with a toast. (Task 5)
4. A resumed fetch must keep the counts of the failed run, or `check --expect` exits 2. A fetch that provably does not end must not resume. (Task 7)
5. The engine rejects a tool result of the wrong shape, and no test catches it. Every tool test asserts an array of text blocks, and the live smoke run covers the engine. (Tasks 4, 7, 10)
6. A flaky connector must not overrun the 10 s hook budget. A fetch that runs out of retry pace ends with a resumable `ok:false` status, and the guard sleeps 500 ms at most. (Tasks 3, 5, 6, 7)
7. A repo with no `.jira-workflow.json` gets no guard action, no Jira call, no toast, and no cache file. (Tasks 4, 5)
8. A change to a `jw-review.sh` reply must fail CI. It must not pass against a stale fake. (Tasks 6, 7)
9. A missing `review_fetch` tool must stop the review. It must not start a hand fetch with other tools. (Task 8)
10. The guard must never deny a create because the guard itself threw or ran out of time. (Task 5)

## File map

| Path (under `plugins/jira-workflow/` unless noted) | Responsibility                                                                                       |
| -------------------------------------------------- | ---------------------------------------------------------------------------------------------------- |
| `hooks/hooks.json`                                 | Adds `"modules": ["./register.ts"]` beside the existing hooks.                                       |
| `hooks/register.ts`                                | Registers the tools and the guard.                                                                   |
| `hooks/lib/script.ts`                              | Runs a plugin script through `$.process.run`.                                                        |
| `hooks/lib/jira.ts`                                | One Atlassian call: retries, file pointers, loud failure.                                            |
| `hooks/lib/cache.ts`                               | Reads and writes the cache through `jw-cache.sh`. Cloud ID. Config check.                            |
| `hooks/lib/issue-types.ts`                         | Discovers, caches, and returns the issue types of a project.                                         |
| `hooks/lib/tools.ts`                               | Registers a model-callable tool and shapes its result.                                               |
| `hooks/lib/guard.ts`                               | The `createJiraIssue` guard.                                                                         |
| `hooks/lib/review-fetch.ts`                        | The `review_fetch` loop.                                                                             |
| `hooks/lib/fixtures.ts`                            | Recorded replies of the real `jw-review.sh`. Generated by `scripts/tests/record-review-fixtures.sh`. |
| `scripts/tests/review-fetch-contract-test.sh`      | Fails when `fixtures.ts` differs from a fresh recording.                                             |
| `hooks/lib/*.test.ts`                              | One test file per module, beside it.                                                                 |
| `scripts/jw-cache.sh`                              | New `issue-types` subcommand.                                                                        |
| `ci/gate.sh`, `ci/test/gate-test.sh` (repo root)   | New `mods` stage.                                                                                    |
| `dev/jira-workflow/smoke-mod.sh` (repo root)       | Live smoke run, by hand.                                                                             |
| `docs/adr/0005-the-mod-is-the-only-fetch-path.md`  | The decision record.                                                                                 |

---

### Task 1: Mod skeleton, script runner, and gate stage

**Files:**
- Create: `plugins/jira-workflow/hooks/register.ts`, `plugins/jira-workflow/hooks/lib/script.ts`, `plugins/jira-workflow/hooks/lib/script.test.ts`
- Modify: `plugins/jira-workflow/hooks/hooks.json`, `ci/gate.sh`, `ci/test/gate-test.sh`

**Interfaces:**
- Produces (`hooks/lib/script.ts`):

```ts
import type { Hook } from 'claude-code'
export type Ctx = Parameters<Hook<'session.start'>>[0]   // the engine object `$`
export type Run = { exitCode: number; stdout: string; stderr: string }
export const runScript: (
  $: Ctx, name: string, args: readonly string[],
  init?: { cwd?: string; stdin?: string; timeoutMs?: number },
) => Promise<Run>
```

`Ctx` is a best guess. If it does not type-check, use the narrowest structural type that the module needs.

- [ ] **Step 1: Write the failing tests** in `script.test.ts`, with `process.run` faked through `on('process.run', …)` as `{ value: { exitCode, stdout, stderr } }`:
  - `runScript runs bash on a script of the plugin`: the faked argv equals `['bash', `${$.plugin.root}/scripts/jw-cache.sh`, 'path']`, and the result carries the faked stdout.
  - `a non-zero exit code returns and never throws`: a faked exit code 3 comes back as `exitCode: 3`.
  - `a process that cannot start rejects`: a faked rejection reaches the caller.
- [ ] **Step 2: Run** `claude plugin test plugins/jira-workflow`. Expected: FAIL, because the module does not exist. Also confirm that the runner finds a test file under `hooks/lib/`. If it does not, move the tests next to `register.ts` and note a ruling in the plan.
- [ ] **Step 3: Implement** `script.ts`, an empty `register.ts` (`export const register: Register = () => {}`), and the `modules` entry in `hooks.json`. Keep the existing `description` and `hooks` keys.
- [ ] **Step 4: Run** the test command again. Expected: PASS. Then run `claude plugin validate plugins/jira-workflow` and `bash ci/validate-plugins.sh`. Expected: both pass, and the validator still lists the three existing hook events.
- [ ] **Step 5: Write the failing gate tests** in `ci/test/gate-test.sh`, following its existing stub style, with a stub `claude` on `PATH`:
  - `mods stage runs validate and test for a plugin that declares modules`: the stub records `plugin validate <dir>` and `plugin test <dir>`.
  - `mods stage skips a plugin without modules`: the stub records no call for it.
  - `mods stage prints NOT RUN and does not fail when claude is missing`.
  - `a failing claude plugin test fails the gate`.
- [ ] **Step 6: Implement** `run_mods` and a `mods` stage in `ci/gate.sh`, after `selftests` and before `versions`. It loops over `plugins/*/hooks/hooks.json` files that have a `modules` key. Run `bash ci/test/gate-test.sh`. Expected: PASS.
- [ ] **Step 7: Commit**

```bash
git add plugins/jira-workflow/hooks ci/gate.sh ci/test/gate-test.sh
git commit -m "feat(jira-workflow): add the mod skeleton and a gate stage for mods"
```

---

### Task 2: `jw-cache.sh issue-types`

**Files:**
- Modify: `plugins/jira-workflow/scripts/jw-cache.sh`, `plugins/jira-workflow/scripts/tests/jw-cache-test.sh`, `plugins/jira-workflow/references/helper-scripts.md`

**Interfaces:**
- Produces:
  - `jw-cache.sh issue-types get <project>` prints one type name per line and exits 0. A miss exits 1 with empty stdout.
  - `jw-cache.sh issue-types get <project> --json` prints the stored array as compact JSON.
  - `jw-cache.sh issue-types put <project> <json array>`. Each entry has `id`, `name`, `subtask`, and `hierarchyLevel`.
  - `jw-cache.sh forget issue-types <project>`.
  - The data lives under `.project_types[<project>]` as `{ types, fetched_at }`.

- [ ] **Step 1: Write the failing tests** in `jw-cache-test.sh`, using its `cache` helper:
  - put then get prints the names in the order given, exit 0.
  - get on a never-written project exits 1 with empty stdout.
  - `get --json` prints entries that keep `id` and `hierarchyLevel`.
  - a second put replaces the list. It does not merge.
  - two projects do not collide.
  - put with a non-array, an empty array, or an entry without `name` exits 2.
  - `forget issue-types P` makes get exit 1 for `P` and leaves other projects alone.
- [ ] **Step 2: Run** `bash plugins/jira-workflow/scripts/tests/jw-cache-test.sh`. Expected: the new cases FAIL.
- [ ] **Step 3: Implement** the subcommand and the `forget` branch. Follow the `sprints` and `issue` branches: `_check_json`, `_write_cache`, `_get_path`. Update the `Usage:` comment. Add the commands to the `jw-cache.sh` section of `helper-scripts.md`, and say there that the cache section avoids the config key name on purpose.
- [ ] **Step 4: Run** the test file. Expected: PASS. Run `ste-lint.pl --no-advisory` on `helper-scripts.md`.
- [ ] **Step 5: Commit** `feat(jira-workflow): cache the issue types of a project`.

---

### Task 3: The Atlassian call wrapper

**Files:**
- Create: `plugins/jira-workflow/hooks/lib/jira.ts`, `plugins/jira-workflow/hooks/lib/jira.test.ts`

**Interfaces:**
- Consumes: `Ctx` from `script.ts`.
- Produces:

```ts
export const SERVER = 'claude.ai Atlassian'
export type ConnectorReason = 'unavailable' | 'tool_error' | 'file_unreadable'
export class ConnectorError extends Error {
  constructor(readonly reason: ConnectorReason, message: string)
}
export type Reply = { text: string; json: unknown | undefined; viaFile: boolean }
export const POINTER: RegExp   // /^Error: result \([\d,]+ characters\) exceeds maximum allowed tokens\. Output has been saved to (\S+\.txt)/
export type Pace = { leftMs: number }   // mutable: each pause takes its time from it
export type Net = { pace: Pace; retries?: number; pauseMs?: number }   // defaults 3 and 2000
export const TOOL_PACE_MS = 6000, GUARD_PACE_MS = 500, GUARD_PAUSE_MS = 500
export const newNet: (paceMs: number, retry?: { retries?: number; pauseMs?: number }) => Net
export const jira: (
  $: Ctx, tool: string, args: Record<string, unknown>, net: Net,
) => Promise<Reply>
```

`jira` joins the text blocks of the reply. It follows a pointer with `$.fs.read` and parses JSON. It retries a rejection or an `isError` reply, pausing through `$.clock` so a test can advance the mocked clock.

Before each pause, `jira` takes `pauseMs` from `net.pace.leftMs`. When less than `pauseMs` is left, it stops and throws the `ConnectorError` of the last failure. Its message says that the retry budget is spent. One `Net` serves one whole dispatch, so every call of that dispatch draws from the same pace.

- [ ] **Step 1: Write the failing tests** with `mcp.call` and `fs.read` faked:
  - `an inline reply returns its text and parsed JSON, viaFile false`.
  - `a pointer reply reads the saved file and returns its JSON, viaFile true`. Use this live reply text as the fixture: `Error: result (86,827 characters) exceeds maximum allowed tokens. Output has been saved to /tmp/r/tool-results/a.txt. Format: JSON with schema: {issues: …}`.
  - `a page whose description says "saved to /tmp/a.txt" is not followed`. The reply text starts with `{"issues"`.
  - `a rejecting call retries 3 times, then throws ConnectorError unavailable`. The pace is 10,000 ms, the call count is 4, and the message names `ANTHROPIC_API_KEY` as one cause.
  - `retries stop when the pace is spent`. The pace is 3,000 ms and the pause is 2,000 ms. A call that always rejects runs 2 times. The error is `unavailable`, with "retry budget" in its message.
  - `two calls share one pace`. The first call's pauses lower `leftMs`, and the second call sees the lower value.
  - `an isError reply retries and then throws ConnectorError tool_error`, with the reply text in the message.
  - `a call that fails once and then succeeds returns the reply`.
  - `an unreadable pointer file throws ConnectorError file_unreadable`.
  - `a reply that is not JSON returns json undefined`.
- [ ] **Step 2: Run** the test command. Expected: FAIL.
- [ ] **Step 3: Implement** `jira.ts`.
- [ ] **Step 4: Run** the test command. Expected: PASS.
- [ ] **Step 5: Commit** `feat(jira-workflow): add the Atlassian call wrapper to the mod`.

---

### Task 4: Cache access, issue-type discovery, and the `issue_types` tool

**Files:**
- Create: `hooks/lib/cache.ts`, `hooks/lib/issue-types.ts`, `hooks/lib/tools.ts`, and one `.test.ts` for each (all under `plugins/jira-workflow/`), and `dev/jira-workflow/smoke-mod.sh` at the repo root
- Modify: `plugins/jira-workflow/hooks/register.ts`

**Interfaces:**
- Consumes: `runScript`, `jira`, `ConnectorError`.
- Produces:

```ts
// cache.ts
export type IssueType = { id: string; name: string; subtask: boolean; hierarchyLevel: number }
export const issueTypesGet: ($: Ctx, project: string) => Promise<IssueType[] | undefined>  // exit 1 -> undefined, exit 2 -> throws
export const issueTypesPut: ($: Ctx, project: string, types: readonly IssueType[]) => Promise<void>
export const configured: ($: Ctx) => Promise<{ ok: true } | { ok: false; root: string }>
  // `jw-config.sh root`, then `test -f <root>/.jira-workflow.json` through $.process
export const resolveCloudId: ($: Ctx, given: string | undefined, net: Net) => Promise<string>
  // given wins; else `cloud-id get`; on exit 1 call getAccessibleAtlassianResources, put the first `id`

// issue-types.ts
export const discoverIssueTypes: ($: Ctx, cloudId: string, project: string, net: Net) => Promise<IssueType[]>
  // getJiraProjectIssueTypesMetadata { cloudId, projectIdOrKey, maxResults: 200 }; reads `issueTypes`
export const issueTypes: ($: Ctx, input: { project: string; cloud_id?: string; refresh?: boolean }, net: Net)
  => Promise<{ types: IssueType[]; source: 'cache' | 'jira' }>

// tools.ts
export const text: (value: string) => { type: 'text'; text: string }[]
export const defineTool: (
  on: On, spec: ToolSpec,
  run: ($: Ctx, input: Record<string, unknown>, net: Net) => Promise<{ text: string; isError?: boolean }>,
) => void
```

`defineTool` registers the spec in `session.start` with `isDeferred: false`. It serves `mcp__jira-workflow__<name>` with a `tool.call` hook that returns `{ result: text(...), isError }`. Each call gets a fresh `newNet(TOOL_PACE_MS)`, which `defineTool` passes to `run`. Before `run`, it calls `configured($)`. Without a config it returns an `isError` result that reads `no .jira-workflow.json at <root>; run jira-setup`, and it makes no other call. A thrown `ConnectorError` becomes an `isError` result that reads `<reason>: <message>`.

The live metadata reply looks like `{ "startAt": 0, "maxResults": 200, "total": 12, "issueTypes": [ { "id": "10075", "name": "Story", "subtask": false, "hierarchyLevel": 0, … } ] }`. Use a trimmed copy as the test fixture.

- [ ] **Step 1: Write the failing tests:**
  - `issueTypes on a cache miss calls Jira once and puts the list`: the faked `process.run` sees `issue-types put DEMO <json>`, and `source` is `jira`.
  - `issueTypes on a hit makes no Jira call`: `source` is `cache`.
  - `refresh true calls Jira even on a hit`.
  - `a reply with no issueTypes throws ConnectorError tool_error`, and nothing is put. A reply whose `total` exceeds the entries returned throws the same.
  - `resolveCloudId prefers the given id, then the cache, then discovery`, and discovery puts the id.
  - `the issue_types tool returns one text block that names every type`.
  - `a connector failure becomes an isError result and puts nothing`.
  - `defineTool gives each call a fresh pace of TOOL_PACE_MS`: a second call to the same tool starts with the full pace, even after the first call spent it.
  - `the tool registers on session.start with isDeferred false`.
  - `configured is true when the root holds .jira-workflow.json and false when it does not`, and the false result names the root.
  - `a tool call in an unconfigured repo returns the jira-setup error`, makes no Jira call, and puts nothing.
- [ ] **Step 2: Run** the test command. Expected: FAIL.
- [ ] **Step 3: Implement** the three modules. Register the `issue_types` tool in `register.ts` with input `{ project: string, cloud_id?: string, refresh?: boolean }`.
- [ ] **Step 4: Run** the test command. Expected: PASS.
- [ ] **Step 5: Write `dev/jira-workflow/smoke-mod.sh PROJECT`** with checks 1 and 4. Tests cannot replace a live run, so this script runs each check headless with `env -u ANTHROPIC_API_KEY claude -p --plugin-dir <absolute plugin dir> --allowedTools <tool>` and prints `PASS` or `FAIL` for each. Later tasks add checks 2 and 3, so number the checks 1 to 4 now and leave room for them.
  1. `issue_types` for the project returns a list that includes `Epic`.
  4. In a directory with no `.jira-workflow.json`, `issue_types` returns an error that names `jira-setup`, and no `.jira-workflow.cache.json` exists there afterward. Run no `createJiraIssue` call for this check, because an unconfigured repo has no guard and the call would write to Jira.

  The script makes two directories with `mktemp -d` and removes both on exit. The first holds `{"jira_projects":["PROJECT"]}` in `.jira-workflow.json` and serves checks 1 to 3. The second stays empty and serves check 4. It resolves the plugin directory to an absolute path before it changes directory. No check runs in a real repo, so no cache file lands in one.
- [ ] **Step 6: Run it live** against `DEMO`: `bash dev/jira-workflow/smoke-mod.sh DEMO`. Expected: `PASS` for checks 1 and 4. A failure means the engine rejected a tool shape or the live behavior differs from the tests. Fix the cause with a test first, then run the script again.
- [ ] **Step 7: Commit** `feat(jira-workflow): discover and cache issue types through the mod`.

---

### Task 5: The `createJiraIssue` guard

**Files:**
- Create: `plugins/jira-workflow/hooks/lib/guard.ts`, `plugins/jira-workflow/hooks/lib/guard.test.ts`
- Modify: `plugins/jira-workflow/hooks/register.ts`, `dev/jira-workflow/smoke-mod.sh`

**Interfaces:**
- Consumes: `issueTypes`, `ConnectorError`.
- Produces: `export const installGuard: (on: On) => void`. It registers `on('tool.call', { tool: 'mcp__claude_ai_Atlassian__createJiraIssue' }, …)`. The inputs `projectKey`, `issueTypeName`, and `cloudId` arrive as top-level fields of `e`.

Behavior:

1. The type matches the cached list, ignoring case: call `next(e)`.
2. The type is absent: refresh once through `issueTypes({ refresh: true })`. If it is present now, call `next(e)`.
3. The type is still absent: do not call `next`. Return `{ deny: 'jira-workflow: "<type>" is not an issue type of <PROJECT>. Valid types: <A, B, C>.' }`.
4. No cache entry: discover first, then apply steps 1 to 3.
5. Discovery throws `ConnectorError`: call `$.ui.toast('jira-workflow: could not verify the issue type; the create goes on')` and `next(e)`.
6. After a passed create, if `ran.isError` is true, refresh the list through `issueTypes({ refresh: true })` and return `ran` unchanged. A refresh failure is ignored.
7. A call with no `projectKey` or no `issueTypeName`: call `next(e)` and touch nothing.

8. No `.jira-workflow.json` at the root, found through `configured($)`: call `next(e)` before anything else. Make no Jira call, show no toast, and write no file.

Register the guard with no `.catch` handler. The plugin-authoring guide suggests `.catch(($, e, next) => next.called ? next(e) : { deny: 'why' })` for a guard, and that handler denies the call when the guard throws or overruns its budget. Without a handler, the engine lets the call go on, and that is the fail-open rule of this guard. The only deny is the explicit one in behavior 3.

The guard builds one `newNet(GUARD_PACE_MS, { retries: 1, pauseMs: GUARD_PAUSE_MS })` per dispatch and passes it to every `issueTypes` call, including the refresh after a rejected create. So the guard sleeps 500 ms at most in the whole dispatch.

- [ ] **Step 1: Write the failing tests**, one per numbered behavior, with `next` counted. Add `a call to another tool is not guarded`. Add `a discovery that always rejects makes 2 Jira calls and sleeps 500 ms in all`, and the call then goes on with a toast. The deny test asserts the full message and that `next` ran zero times.
- [ ] **Step 2: Run** the test command. Expected: FAIL.
- [ ] **Step 3: Implement** the guard and call `installGuard(on)` from `register.ts`.
- [ ] **Step 4: Run** the test command. Expected: PASS.
- [ ] **Step 5: Add check 3 to `smoke-mod.sh` and run it live** against `DEMO`. Check 3: a `createJiraIssue` call for the type `NoSuchType` in the project is denied, and the deny message lists the valid types. The guard blocks the call before Jira sees it, so nothing is written. Run no other write. Expected: `PASS` for checks 1, 3, and 4.
- [ ] **Step 6: Commit** `feat(jira-workflow): block createJiraIssue calls with an unknown issue type`.

---

### Task 6: `review_fetch`, the fetch loop

**Files:**
- Create: `plugins/jira-workflow/hooks/lib/review-fetch.ts`, `plugins/jira-workflow/hooks/lib/review-fetch.test.ts`, `plugins/jira-workflow/hooks/lib/fixtures.ts` (generated), `plugins/jira-workflow/scripts/tests/record-review-fixtures.sh`, `plugins/jira-workflow/scripts/tests/review-fetch-contract-test.sh`, and the canned inputs under `plugins/jira-workflow/scripts/tests/fixtures/review-fetch/`

**Interfaces:**
- Consumes: `runScript`, `jira`, `Net`, `ConnectorError`, `resolveCloudId`, and these script contracts from `references/helper-scripts.md`: `queries`, `pages`, `paginate`, `prepare`.
- Produces:

```ts
export type Plan = { name: string; kind: 'count' | 'pages'; tool: string; jql: string; fields: string[];
                     maxResults: number; save: string; searchResultMode?: string }
export type Counts = { containers: number; children: number; recent_closed: number; probe: number }
export type Status =
  | { ok: true; applies: false }
  | { ok: true; input: string; counts: Counts; complete: string[] }
  | { ok: false; query: string; reason: string; complete: string[]; counts: Record<string, number>;
      saved: { query: string; page: number; path: string }[]; workdir: string }
export const reviewFetch: ($: Ctx, input: { project: string; cloud_id?: string; previous?: Status }, net: Net)
  => Promise<Status>
```

This task ports steps 1 to 6 of the old fetcher runbook (`agents/jira-review-fetcher.md`). The runbook is the contract. Task 7 adds the probe, the resume, and the tool registration. Task 6 returns `probe: 0`.

`fixtures.ts` holds one `Run` per scenario, recorded from the real script (`Run` comes from `script.ts`). The `process.run` fake in the tests returns these values and never a reply that a person typed. The names are:

```ts
export const queriesApplies: Run, queriesNotApplicable: Run, pages120: Run,
  paginateMore: Run, paginateDone: Run, paginateCursorRepeat: Run, paginateNoNewKeys: Run,
  paginatePageBound: Run, prepareOk: Run, prepareMissingFile: Run
```

Reply shapes verified live: a count reply is `{"issues":{"totalCount":108,"nodes":[],…}}`, so N is `issues.totalCount`. A page reply is `{"issues":{"nodes":[…],"pageInfo":{"hasNextPage":…,"endCursor":…}}}`.

- [ ] **Step 1: Write the contract test and the recorder.** `record-review-fixtures.sh [--stdout]` runs the real `jw-review.sh` on the canned inputs. It works in a fresh temp directory with relative file names, so the stderr lines stay the same on every run. It prints `fixtures.ts`, and without `--stdout` it writes `hooks/lib/fixtures.ts`. `review-fetch-contract-test.sh` has two cases. The first is `fixtures.ts equals a fresh recording`, and its failure message says to run the recorder. The second is `a tampered fixtures file fails the comparison`, which points `FIXTURES_FILE` at a changed copy.
- [ ] **Step 2: Run** the contract test. Expected: FAIL, because `fixtures.ts` does not exist. Run the recorder, then run the contract test again. Expected: PASS. Read each recorded `Run` once, and check that the exit codes agree with the "Exit codes" section of `helper-scripts.md`.
- [ ] **Step 3: Write the failing mod tests** with `mcp.call` and `fs` faked, and with `process.run` answering from `fixtures.ts`. The fake picks the fixture by script and subcommand, so it plays `queries`, `pages`, `paginate`, and `prepare`. No test types a script reply by hand. A test that needs a cursor reads it from the fixture.
  - `applies false from queries returns { ok: true, applies: false } and fetches no page`.
  - `every count call comes before the first page call`.
  - `a count of 120 fetches pages with nextPageToken from the paginate cursor`, and the first page call carries no token.
  - `an inline page and a pointer page both end up as files in the work directory with the same content`.
  - `a count of 0 writes the constant empty page, runs paginate on it, and fetches no page`.
  - `paginate exit 3 cursor_repeat returns ok false with that reason, the query, the saved pages, the counts, and the workdir`.
  - `prepare exit 2 returns ok false with its message as the reason`.
  - `a connector failure mid-query returns ok false with a reason that starts "connector:"`, never a success.
  - `a spent pace ends the fetch with ok false`: the pace is 3,000 ms, so the third retry of one page is refused. The status has reason "connector: unavailable", the pages saved so far, and the workdir.
  - `success returns the four counts and complete names, with recent-closed hyphenated in complete and recent_closed underscored in counts`.
  - `the run writes the types reply to types.json and runs queries with --project`.
- [ ] **Step 4: Run** the test command. Expected: FAIL.
- [ ] **Step 5: Implement** `reviewFetch`. Make the work directory with `$.process.run(['mktemp', '-d'])`. Pass `net` to every `jira` and `resolveCloudId` call. Catch `ConnectorError` inside `reviewFetch` and turn it into a failure status. Replace `{page}` in a plan line's `save` with the page number, and join it to the work directory.
- [ ] **Step 6: Run** the test command and `bash plugins/jira-workflow/scripts/tests/review-fetch-contract-test.sh`. Expected: PASS.
- [ ] **Step 7: Commit** `feat(jira-workflow): fetch the review data in the mod`. Include the recorder, the contract test, the canned inputs, and `fixtures.ts`.

---

### Task 7: `review_fetch`, probe, resume, and the tool

**Files:**
- Modify: `plugins/jira-workflow/hooks/lib/review-fetch.ts`, `plugins/jira-workflow/hooks/lib/review-fetch.test.ts`, `plugins/jira-workflow/hooks/register.ts`, `dev/jira-workflow/smoke-mod.sh`, `plugins/jira-workflow/hooks/lib/fixtures.ts`, `plugins/jira-workflow/scripts/tests/record-review-fixtures.sh`

**Interfaces:**
- Consumes: Task 6 and `defineTool`.
- Produces: the `review_fetch` tool with input `{ project: string; cloud_id?: string; previous?: object }`. Its result is one text block that holds the `Status` JSON. `isError` is true when `ok` is false.

Port steps 7 and 8 and the Resume section of the runbook.

Before the tests, add two scenarios to `record-review-fixtures.sh`: `queriesProbe` and `queriesProbeNone`. They record `queries --probe-from` on a `prepare` output with several empty open containers and on one with none. Run the recorder, commit the new `fixtures.ts` with this task, and write the probe tests against those two values.

- [ ] **Step 1: Write the failing tests:**
  - `no probe lines gives probe 0 and one prepare run`.
  - `probe lines run count and pages like any query, and probe is the sum of their counts`.
  - `the second prepare run gets one --probe flag per saved probe page`, and `prepared.json` is written again.
  - `a previous failure with reason cursor_repeat, no_new_keys, or page_bound is returned unchanged and makes no call`.
  - `resume reuses previous.workdir and previous.counts, skips every query in complete, and makes no new count call for a query that has a count`.
  - `resume continues the failing query from the last cursor in its state file and numbers new pages after the saved ones`.
  - `resumed success reports the counts of the failed run`.
  - `a fetch that ended on a spent pace resumes on a fresh pace and completes`: the first run fails with a pace of 3,000 ms, and the second run, with a new `Net`, finishes with the same counts.
  - `the review_fetch tool returns one text block with the status JSON, and isError true on ok false`.
  - `a connector failure during the probe returns ok false`.
- [ ] **Step 2: Run** the test command. Expected: FAIL.
- [ ] **Step 3: Implement** the probe, the resume, and the registration through `defineTool` in `register.ts`.
- [ ] **Step 4: Run** the test command. Expected: PASS.
- [ ] **Step 5: Add check 2 to `smoke-mod.sh` and run it live** against `DEMO`. Check 2: `review_fetch` returns `"ok":true` with four counts, and `jw-review.sh check --expect …` on its `input` exits 0. Expected: `PASS` for all four checks. Task 8 does not start until this passes, so the fetcher agent stays in place until its replacement works.
- [ ] **Step 6: Commit** `feat(jira-workflow): add the probe and resume to review_fetch`.

---

### Task 8: Replace the fetcher agent

**Files:**
- Delete: `plugins/jira-workflow/agents/jira-review-fetcher.md`, `plugins/jira-workflow/scripts/tests/jira-review-fetcher-test.sh`
- Modify: `skills/jira-hierarchy-review/SKILL.md`, `skills/jira-routine/SKILL.md`, `scripts/tests/jira-hierarchy-review-skill-test.sh`, `scripts/tests/review-wiring-test.sh`, `README.md`, `settings.example.md`, `references/helper-scripts.md`, and the repo `CLAUDE.md` (all under `plugins/jira-workflow/` except `CLAUDE.md`)

- [ ] **Step 1: Update the tests first.** In `jira-hierarchy-review-skill-test.sh`, change the assertions that name the fetcher: the skill calls `mcp__jira-workflow__review_fetch` after it resolves the project, then runs check, digest, and plan. The skill passes `project` and `cloud_id`. The skill stops when the status is `"ok":false`. Check takes every count the tool returns. In `review-wiring-test.sh`, change the README assertion so it names the tool and not the agent. Add one case: no file under `agents/` or `scripts/tests/`, other than `review-wiring-test.sh` itself, mentions `jira-review-fetcher`. Replace the two routine assertions with one case. The two old assertions check the `| hierarchy-review` row and the "only print" rule. The new case says that `skills/jira-routine/SKILL.md` has no `hierarchy-review` row. It also says that neither `README.md` nor the root `CLAUDE.md` claims that `jira-routine` runs the review. Add two more cases to `jira-hierarchy-review-skill-test.sh`. The first says that the skill tells the model to stop when `mcp__jira-workflow__review_fetch` is not available, and to fetch no page with any other tool. The second says that its `allowed-tools` list holds no `searchJiraIssuesUsingJql`.
- [ ] **Step 2: Run** `bash plugins/jira-workflow/scripts/tests/jira-hierarchy-review-skill-test.sh` and `review-wiring-test.sh`. Expected: FAIL.
- [ ] **Step 3: Edit** the skill. Step 2 calls the tool with `project` and `cloud_id`. The `allowed-tools` list becomes `["Bash", "Read", "mcp__jira-workflow__review_fetch"]`. The resume offer passes the failure object as `previous`. Add a stop rule to Step 2: when the tool is not available, stop and say that the mod did not load. Name three causes: Claude Code older than 2.1.287, a session that is not a terminal, and a module that failed to load. Fetch no page with any other tool, because a hand fetch can drop pages without notice. Replace "A small agent fetches the data" with the mod tool. Delete the two files. Edit `jira-routine`: delete the `hierarchy-review` table row and the paragraph under the table that starts "The hierarchy review needs the plugin scripts". A cloud routine cannot run the mod, so the scheduled review ends here. Point to `jira-cron` in the README for a recurring in-session run. Edit the README, where one sentence says that `jira-routine` can run it every week. Edit `CLAUDE.md`, where one clause says that `jira-routine` can schedule it. Edit the `jw-review.sh` section of `helper-scripts.md`. In the `report_issue` row of `settings.example.md`, add that no skill reads the key now. In the `jw-review.sh` section, replace the sentence that names the agent. Replace the last "Known limits" bullet about inline pages with a bullet that says the mod writes inline pages directly.
- [ ] **Step 4: Run** the two test files, `bash ci/validate-plugins.sh`, and `bash ci/lint-skills.sh`. Expected: PASS. Run `ste-lint.pl --no-advisory` on each changed `.md` file.
- [ ] **Step 5: Commit** `refactor(jira-workflow): remove the fetcher agent for the mod tool`.

---

### Task 9: Issue types in skills, docs, and fixtures

**Files:**
- Create: `plugins/jira-workflow/scripts/tests/issue-types-wiring-test.sh`
- Modify: `skills/jira-create/SKILL.md`, `references/conventions.md`, `scripts/tests/jw-cache-test.sh`, `scripts/tests/jw-config-test.sh`, `scripts/tests/align-lib.sh` (all under `plugins/jira-workflow/`)

An audit grep showed that only `jira-create` calls `getJiraProjectIssueTypesMetadata` among the skills. No other skill needs an edit.

- [ ] **Step 1: Write the failing test** `issue-types-wiring-test.sh`, with the `has_text` helper style of `review-wiring-test.sh`:
  - `conventions.md does not draw the hierarchy as Story / Bug / Task`.
  - `jira-create fetches the type list with the issue_types tool` and lists `mcp__jira-workflow__issue_types` in `allowed-tools`.
  - `jira-create reads a new issue back with getJiraIssue and says never JQL`. This case already passes. It pins the text.
  - `jira-create falls back to getJiraProjectIssueTypesMetadata when the issue_types tool is missing`.
  - `jira-create Step 6 names the createJiraIssue arguments projectKey, issueTypeName, and cloudId, and not project.key or issuetype.name`. The live tool schema requires `cloudId`, `projectKey`, `issueTypeName`, and `summary`, and the guard reads `issueTypeName`.
- [ ] **Step 2: Run** the new test. Expected: the first, second, fourth, and fifth cases FAIL.
- [ ] **Step 3: Edit** `conventions.md`. The hierarchy sketch names no work item types. It says the site's own types apply and points to the `issue_types` tool. The bullet "Stories/Bugs/Tasks are sprint-plannable units" says "Work items". The sentence "An investigation type may be `Task`…" drops `Task`. Edit `jira-create` Step 1. It calls the `issue_types` tool in place of `getJiraProjectIssueTypesMetadata`. When the tool is missing, it calls `getJiraProjectIssueTypesMetadata` itself and writes no cache. That call is read-only and its reply is small. Keep the "cannot fetch" fallback text. Edit Step 6: replace `project.key` with `projectKey` and `issuetype.name` with `issueTypeName`, and add `cloudId` to the list of arguments.
- [ ] **Step 4: Change the fixtures.** Replace `Task` with `Discovery` in the seven places: `jw-cache-test.sh` (5), `jw-config-test.sh` (1), `align-lib.sh` (1). Run the three test files and the new one. Expected: PASS.
- [ ] **Step 5: Run** `bash ci/lint-skills.sh` and `ste-lint.pl --no-advisory` on the changed `.md` files. Commit `fix(jira-workflow): stop teaching a Task type that sites may lack`.

---

### Task 10: ADR, documentation, live smoke run, and release

**Files:**
- Create: `docs/adr/0005-the-mod-is-the-only-fetch-path.md`
- Modify: `plugins/jira-workflow/README.md`, repo `CLAUDE.md`, `plugins/jira-workflow/.claude-plugin/plugin.json`, `.claude-plugin/marketplace.json`

- [ ] **Step 1: Write the ADR.** Use the format of ADR 0004: front matter `status: accepted`, a title, a short decision paragraph, `## Considered Options`, `## Consequences`. Options:
  - Keep the agent as a fallback. Rejected: it is a second path to test, and the owner is the only user.
  - Port the fetch logic to TypeScript. Rejected for now: the jq logic has its own tests, and the mod reuses it through `$.process`.
  - The mod as the only path. Chosen.

  Consequences:
  - It needs Claude Code 2.1.287 or later, in a terminal, with an early-access API.
  - Tests miss engine shape errors, so a smoke run is part of each release.
  - An API key in the environment disables the connectors.
  - A cloud routine cannot run the mod, so `jira-routine` no longer schedules the review.
- [ ] **Step 2: Document** the mod in the README and `CLAUDE.md`. Cover the `review_fetch` and `issue_types` tools, the guard and its fail-open rule, the requirements above, and the `jw-cache.sh issue-types` commands. Keep each addition short.
- [ ] **Step 3: Read `dev/jira-workflow/smoke-mod.sh` again.** Tasks 4, 5, and 7 wrote it. It must hold all four checks, and its header comment must name the command and say what each check proves. Name the command in the repo `CLAUDE.md`.
- [ ] **Step 4: Run the full smoke script** against `DEMO`: `bash dev/jira-workflow/smoke-mod.sh DEMO`. Expected: four `PASS` lines. A failure here means the engine rejected a tool shape or the live behavior differs from the tests. Fix the cause with a test first, then run the script again.
- [ ] **Step 5: Run the gate** (`bash ci/gate.sh`). Expected: every stage that ran passes, and the `mods` stage shows `PASS`. Run `ste-lint.pl --no-advisory` on each new or changed `.md` file.
- [ ] **Step 6: Bump** the version to 0.22.0 in both manifests. Run `bash ci/check-version-bumps.sh` with `STRICT_MODE=true`. Expected: PASS.
- [ ] **Step 7: Commit** `chore(jira-workflow): bump to 0.22.0` for the manifests, and `docs(jira-workflow): record that the mod is the only fetch path` for the ADR and docs. The version bump is the last commit.
