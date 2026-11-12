# Mod and Jira cache design

**Date:** 2026-11-06
**Status:** draft for review
**Scope:** one design, two phases. Each phase gets its own plan and its own release.

## Intent

The jira-workflow plugin pays a model for work that code can do. The hierarchy review spends tokens on a small model that only fetches and saves pages. Skills ask the model to read long parent chains to decide where an issue belongs. Sessions guess issue types and hit a 400 from Jira.

The backlog also hides work. An old issue stays open after a newer issue covers the same ground, and nobody notices. Today the only way to find out is to read many issues.

This design adds a Claude Code mod to the plugin. The mod talks to Jira in code, caches what Jira says, and ranks issues by text similarity. Skills then read a short ranked list in place of the backlog. The model still makes every judgment, as ADR 0004 requires.

## What the spike proved

A throwaway mod ran against the live DEMO project on Claude Code 2.1.319. It proved these facts:

- `$.mcp.call("claude.ai Atlassian", "searchJiraIssuesUsingJql", …)` returns live data. A 50-issue page took about 0.9 s and used no model tokens.
- A page over about 25,000 tokens comes back as a text pointer: `Output has been saved to <path>.txt`, with `isError` false. A mod follows it with `$.fs.read` on the absolute path (limit 4 MiB) and parses the file.
- `claude plugin test` fakes the Jira call with `on('mcp.call', …)`. A test run took 0.18 s.
- A test does not catch an engine-side shape error. A hook's `result` must be a string or an array of content blocks. The test passed an object that the live engine rejected. Each tool needs a live smoke run.
- `hooks/hooks.json` can hold `hooks` and `modules` together. The validator lists both.
- A module can import sibling files, such as `./lib/text`. This worked in the test, in validation, and live.
- `ANTHROPIC_API_KEY` in the environment disables the claude.ai connectors in headless runs. A headless smoke run must unset it.

## What exists

- `jw-cache.sh` owns `.jira-workflow.cache.json` in the consuming project. It holds transitions, field roles, sprints, the cloud ID, and the issue chain.
- `jw-review.sh` has seven commands. `queries`, `pages`, and `paginate` plan and bound the fetch. `prepare`, `check`, `digest`, and `plan` are pure functions of saved Jira data.
- The `jira-review-fetcher` agent runs the fetch on a small model. Its runbook is the contract for the loop: page, save, count, stop.
- `jira-align` judges an issue against its ancestors. ADR 0004 keeps that judgment advisory and unstored.
- `jira-create` fetches the issue types of a project before it creates anything. A session that skips the skill can still call `createJiraIssue` with a type that does not exist.

## Goals

- Fetching Jira data costs zero model tokens.
- A session cannot create an issue with a type that the project lacks.
- A person can ask "does an issue already cover this?" and get a short ranked list with key, status, age, and the terms that matched.
- A person can ask "is there a better parent for this issue?" and get ranked containers, with the current parent's rank shown.
- A person can find old open issues that a newer issue overlaps.
- The model reads a ranked list and one passage per ancestor. It does not read the tree.
- Every mod function has a test that runs in under a second. Each tool also has a live smoke run.

## Non-goals

- Embeddings or a vector database. The ranking interface stays small so a later phase can swap the ranking function.
- A rewrite of the jq scripts in TypeScript. `prepare`, `check`, `digest`, and `plan` stay as they are.
- Any write to Jira beyond what skills already do. The guard blocks or passes a create call. It never rewrites one.
- Support for a Claude Code older than 2.1.287, for a surface other than the terminal, or for a user other than the owner.
- KPI ids, and a check that each issue names the KPI it moves. In phase 2, `chain_context` hands the model the KPI section of each ancestor, and the model judges which KPI an issue moves. A later project can add the ids and a mechanical link check.
- A background sync process.
- A shared mirror. Each person builds a mirror from Jira.

## Anti-goals

These outcomes count as failure even if the code works:

- A ranking result that reads like a verdict. A score is text similarity, not a decision.
- A stale mirror that looks fresh. Every ranked answer shows when the mirror last synced.
- A guard that blocks a valid create because the guard itself failed.
- An empty result when the connector is missing. A missing connector must fail with its reason.
- A mirror file inside a git tree, or one mirror build for each worktree.

## Decisions

The owner made these decisions:

- ADR 0004 stays as written. Judgment is advisory and unstored. Jira is the record of an accepted or dismissed judgment. The plugin stores no judgment and no verdict memo.
- The index ranks. It does not decide. The model judges only a close call or a low score, and the question "does this meet the business need".
- The mod is the only fetch path. The `jira-review-fetcher` agent goes away, with its tests.
- The owner is the only user. The design targets Claude Code 2.1.287 or later in a terminal.
- The other session's request for issue-type discovery joins this effort as part of phase 1.
- A Strategic Initiative is not a standing charter. It keeps its lifecycle: it ends when the team meets or drops the objective. The review gains no charter exemption and no `review-due` check. Its description still holds Purpose, KPIs, Out of scope, and Decisions, and the KPIs stay the yardstick for the Programs under it.

I made these calls. Each is open to change:

- **Reuse the jq scripts through `$.process`.** The fetch loop asks `jw-review.sh queries` for the plan and `jw-review.sh paginate` for each stop decision. This keeps one source of truth for termination. It costs a process spawn per page. Port the logic only if that cost shows up.
- **One writer per file.** `jw-cache.sh` stays the only writer of `.jira-workflow.cache.json`. The mod writes to it through the script. The mod alone owns the mirror.
- **Rank in TypeScript with BM25.** It needs no binary, runs in memory, and tests in milliseconds. SQLite full-text search would add a terminal-only dependency and a harder test.
- **Sweep results are hints, not findings.** The review gets no new finding code. A finding code promises the same bytes for every teammate, and a mirror depends on its sync time.
- **The guard fails open on its own failure and closed on a confirmed mismatch.**
- **The mirror covers `jira_projects`.** An ancestor outside those projects is fetched live by key, never mirrored.
- **The mirror is user-level.** A linked worktree that carries its own committed config keeps its own root, so an in-repo mirror would rebuild once per worktree. The owner chose a directory in the Claude config dir, keyed by site and project.
- **Scripts read issue types through `jw-cache.sh`.** `jw-config.sh` stays free of cache access. A skill uses the `issue_types` mod tool.
- **A close match in `jira-create` asks and never blocks.**

## Architecture

```
Jira --(mod, $.mcp.call)--> metadata cache   .jira-workflow.cache.json   (written through jw-cache.sh)
                        --> ticket mirror    <config dir>/jira-workflow/mirror/<cloudId>/<PROJECT>/   (written by the mod)
saved pages + cache --(jq scripts, unchanged)--> findings, digest, plan
mirror --(mod, BM25)--> ranked candidates
skills read the digest or the candidates and add judgment (ADR 0004)
```

The mod lives in `plugins/jira-workflow/hooks/`. `hooks.json` gains a `modules` entry next to the existing hooks. `register.ts` registers the hooks and tools. Helpers sit in `hooks/lib/`. Tests sit beside the code as `*.test.ts`.

## Phase 1: mod, fetch, issue types, guard (release 0.22.0)

1. **Mod skeleton.** Add the module, the first tool, and the tests. Add a `.gitignore` note for the mirror. Add ADR 0005, "The mod is the only fetch path".
2. **`review_fetch` tool.** It takes the project, an optional cloud ID, and an optional `previous` resume object. It does everything the fetcher runbook does. It runs the main queries, then `prepare`, then the probe queries from `jw-review.sh queries --probe-from`, then `prepare` again. It saves each page in a work directory and follows file pointers. On success it returns the work directory and the four server counts: `containers`, `children`, `recent_closed`, and `probe`. On failure it returns an object that carries the counts and the work directory. The skill then runs `check` and `digest` with Bash, as it does today.
3. **Remove the fetcher.** Delete `agents/jira-review-fetcher.md` and `jira-review-fetcher-test.sh`. Update the skill, the references, the README, `CLAUDE.md`, and the wiring test.
4. **Issue-type discovery.** Fill a per-project list from `getJiraProjectIssueTypesMetadata`. Store it in the cache file through `jw-cache.sh issue-types put <project>`. Read it with `jw-cache.sh issue-types get <project>`. The command prints one type name per line, and exits 1 on a miss with empty output, as the other `get` commands do. The config key `issue_types` holds per-type settings and is a different thing, so the cache section must not share that name. `jw-config.sh` never reads the cache. A skill gets the list from a mod tool named `issue_types`. The tool reads the cache first and discovers on a miss.
5. **Guard.** A `tool.call` hook on `mcp__claude_ai_Atlassian__createJiraIssue` compares the type with the cached list for the project in the call, whatever that project is. On a miss it refreshes the list once. If the type is still absent, the hook denies the call and lists the valid types. A rejected create also teaches the cache: the `allowedValues` in the error fill the list. The server name sits in one constant, because the whole plugin already uses the `claude_ai_Atlassian` connector. A type change through `editJiraIssue` is not covered.
6. **Drop the Task assumption.** Remove the literal Story, Bug, and Task wording from `conventions.md`. Change the test fixtures to a type set without Task, so no code can lean on it.
7. **Read back by key.** `jira-create` reads a new issue with `getJiraIssue`. A JQL search right after a create can miss issues because of index lag.
8. **Smoke script.** One documented command runs each tool headless with `env -u ANTHROPIC_API_KEY claude -p --plugin-dir`. It checks the fetch counts against the server.

## Phase 2: mirror and ranking (release 0.23.0)

1. **Mirror.** The mod mirrors every project in `jira_projects`. It keeps `<config dir>/jira-workflow/mirror/<cloudId>/<PROJECT>/` with JSONL shards of at most 1 MiB and a `meta.json`. The config dir is `CLAUDE_CONFIG_DIR`, else `~/.claude`. The mirror sits outside every repo, so every repo and worktree of one person shares it. Each record holds key, type, status, resolution, summary, a capped description, labels, parent, created, and updated. `meta.json` holds the project, the sync time, the watermark, and the count.
2. **Sync.** The first sync lists the whole project. Later syncs ask for `updated` at or after the watermark, with a one-day overlap. After each sync the mod compares the server count of `project = X` with the mirror count. A difference triggers a key-only listing that adds missing keys and drops deleted ones.
3. **Lazy refresh.** A ranking tool refreshes the mirror first when it is older than a configured age. No background process runs.
4. **Ranking.** BM25 runs in memory over the shards. It weights the summary above the description. It keeps issue keys as tokens. A container's text includes the summaries of its children. Ties break by key, so the same mirror gives the same order.
5. **Tools.**
   - `similar_issues` takes text or an issue key and returns ranked issues.
   - `parent_candidates` takes an issue and returns ranked open containers from every mirrored project, with the current parent's rank shown.
   - `superseded_scan` takes a project and returns pairs. Each pair has an old open issue that has not changed for a set time, and a newer issue with a high score. It lists hints only.
   - `chain_context` takes an issue and returns, for each ancestor, the type, the summary, and the sections that `hierarchy.required_sections` names. The tool reads an ancestor from the mirror when the mirror holds it. For an ancestor in an unmirrored project, it fetches the issue live by key. This is the passage the model judges for "meets the business need".
6. **Skills.** `jira-create` looks for similar open issues before it creates. When the top score reaches the similarity threshold, it shows the matches and asks whether to use one, link to one, or create anyway. It never stops the create. Below the threshold it prints one line with the sync time and goes on. `jira-align` and `jira-groom` read `parent_candidates` and `chain_context` before they judge. `jira-hierarchy-review` adds `superseded_scan` hints to its report.
7. **Labels.** Every ranked answer says "text similarity, not judgment" and shows the sync time.

## Testing

- Each module under `hooks/lib/` has a test file. Tests fake `mcp.call`, `process.run`, and `fs` with the test kit.
- The BM25 module has golden tests. Same input, same order.
- The fetch loop has tests for a file pointer, a repeated cursor, a page bound, a count mismatch, and a resume.
- The guard has tests for a hit, a miss that refreshes, a confirmed mismatch, and a discovery failure.
- The smoke script covers what tests cannot: the engine's checks on tool output, the real connector, and the real size limit.
- The gate runs `claude plugin validate` and `claude plugin test` as new stages. The smoke script runs by hand.

## Constraints

- Claude Code 2.1.287 or later. The mod API is early access and can change.
- `$.process` works in the terminal only.
- `$.fs.read` stops at 4 MiB, so a shard stays under 1 MiB.
- An MCP result over about 25,000 tokens arrives as a file pointer.
- A JQL search can lag behind a create.
- Each release bumps `plugin.json` and `marketplace.json` together, as the repository rules require.

## Left to the builder

- File and module names under `hooks/lib/`.
- Tokenizer and stemming details, the BM25 constants, and the field weights.
- The description cap in the mirror.
- The settings keys and defaults: mirror age, similarity threshold, and the age that makes an issue old.
- The shape of `issue_types` in the cache file.
- Where the status line shows sync age, if at all.
- The wording of the guard's deny message.
- Whether the CI workflow installs the Claude CLI to run mod tests, or the gate runs them only on the owner's machine.

## Open questions

None. A fresh reviewer read this design and asked six questions. The owner's own words and the repository answered them, and the answers are in the sections above.

## Appendix: the source request

A second session in this project, working on a DEMO ticket, sent this request on 2026-11-06. It is the origin of phase 1, steps 4 to 7.

- **Problem.** DEMO never had a Task issue type. The session called `createJiraIssue` with type "Task" four times, and Jira returned a 400, "Specify a valid issue type". The error lists the valid types in `allowedValues`.
- **Cause.** The session skipped the `jira-create` skill, whose Step 1 already fetches the type list. The plugin still teaches Task: `references/conventions.md` draws the hierarchy as "Story / Bug / Task". The fixtures in `jw-cache-test.sh`, `jw-config-test.sh`, and `align-lib.sh` use Task.
- **Requested, in order of value.**
  1. Cache the discovered type list per project, filled from `getJiraProjectIssueTypesMetadata` and from the `allowedValues` of a rejected create.
  2. Expose the list, and make every skill that names a type read from it. Drop the literal Story, Bug, and Task wording from the docs and examples.
  3. Guard sessions that bypass the skills with a hook on `createJiraIssue`. On a mismatch the hook blocks and lists the valid types.
  4. Make the test fixtures use a type set without Task.
- **Separate find.** A JQL search right after four creates returned two of the four keys, because of index lag. `getJiraIssue` by key returned all four. `jira-create` must read back by key.
