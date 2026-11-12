# Mod and Jira Cache, Phase 2 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Mirror every project in `jira_projects` on disk and rank the mirror with BM25. Give the model four tools that read the ranking: `similar_issues`, `parent_candidates`, `chain_context`, and `superseded_scan`. Four skills use them. Release 0.23.0.

**Architecture:** The mod syncs each project into a user-level directory, `<config dir>/jira-workflow/mirror/<cloudId>/<PROJECT>/`, as JSONL shards through the paging loop of phase 1. A pure BM25 module ranks records in memory. Each tool is a thin wrapper. It loads the mirror, refreshes it when old, ranks, and prints a short list with the sync time. The jq scripts keep the rules, and `chain_context` reuses the section parser of `jw-sections.jq` through one new script. The mod stores no judgment (ADR 0004).

**Tech Stack:** TypeScript (Claude Code mod API), bash, jq 1.6-compatible filters, `claude plugin test`, `claude plugin validate`.

**Spec:** `docs/superpowers/specs/2026-11-06-mod-and-jira-cache-design.md`, section "Phase 2". Phase 1 shipped as 0.22.0. Its plan, `docs/superpowers/plans/2026-11-06-mod-and-jira-cache-phase-1.md`, holds the rulings that this plan builds on.

## Global Constraints

- Claude Code 2.1.287 or later, terminal only. The module code is early access and can change.
- Server name `claude.ai Atlassian`, in the one constant `SERVER` of `hooks/lib/jira.ts`. Plugin tools are named `mcp__jira-workflow__<tool>`.
- A tool result is `[{ type: 'text', text }]`, with `isError: true` on failure. `serve()` in `hooks/lib/tools.ts` builds it. Never return `{ content, isError }`. `claude plugin test` cannot catch that error, so only a live run does.
- A hook has 10 s of its own time. The clock stops during `next(e)` and every `$` call, except `$.clock.sleep`. **The module's own code counts.** Parsing a mirror and ranking it burn this budget. Retry pauses draw from the shared `Pace` (`TOOL_PACE_MS` 6000).
- The engine refuses a `$` that reaches a const arrow or a callback parameter. Pass `$` to function declarations only. The `serve($, net => tool($, e, net))` closure in `register.ts` is allowed.
- `$.fs` has `read` (4 MiB limit), `write` (creates directories), `list`, `exists`, and `stat`. It has no delete, rename, or append. Delete through `$.process.run(['rm', …])`. Read the time with `$.clock.now()`, so tests control it.
- Every search uses `maxResults: 50`. `jw-review.sh paginate` bounds a fetch as `ceil(N / 50) + 2`.
- The mod acts only in a repo whose root holds `.jira-workflow.json`. `jw-cache.sh` stays the only writer of `.jira-workflow.cache.json`. The mod alone writes the mirror.
- The mirror lives outside every repo, in `<config dir>/jira-workflow/mirror/<cloudId>/<PROJECT>/`. The config dir is `$.env.get('CLAUDE_CONFIG_DIR')`, else `$.env.get('HOME')` plus `/.claude`. The engine needs each variable name as a string literal. One person has one mirror for each site and project, shared by every repo and worktree.
- A shard stays under 1 MiB, measured in UTF-8 bytes.
- Every ranked answer shows the sync time of each mirror it read and says "text similarity, not judgment".
- ADR 0004 stays as written. The mod stores no verdict and no judgment. Jira is the record.
- Shell and jq code must run under jq 1.6. macOS BSD `sed` needs `-i ''`, so prefer the Edit tool.
- Prose follows STE. Lint each changed `.md` file with `~/.claude/skills/ste/scripts/ste-lint.pl --no-advisory <file>`. Run `format-md-tables` on a file after a table edit.
- Commits stay local. Push only when the owner says "push". No `Co-Authored-By` line.
- Bump `plugin.json` and `marketplace.json` together to 0.23.0 in the last commit of the branch.
- Headless smoke runs need `env -u ANTHROPIC_API_KEY`. Smoke runs are by hand: `bash dev/jira-workflow/smoke-mod.sh PROJECT`.
- Test commands: `claude plugin test plugins/jira-workflow` for the mod, `bash plugins/jira-workflow/scripts/tests/<name>-test.sh` for a shell test, `bash ci/gate.sh` before the final commit.

## Plan decisions

These rulings adjust or complete the spec. Each costs little if wrong.

1. **The paging loop is shared.** Task 1 moves it out of `review_fetch`. The mirror lists issues through the same loop, so `paginate` stays the one judge of termination.
2. **The mirror is user-level.** It lives in `<config dir>/jira-workflow/mirror/<cloudId>/<PROJECT>/`, outside every git tree. A linked worktree that carries its own committed `.jira-workflow.json` keeps its own root, so an in-repo mirror would rebuild once per worktree. A user-level mirror is shared by every repo and worktree of one person, and it needs no `.gitignore`. This replaces the spec's `.jira-workflow.mirror/` path, and the spec carries the amendment. The owner chose it.
3. **A sync writes a new generation, then `meta.json`, and keeps the previous generation.** A crash before `meta.json` leaves the old mirror whole. A reader that holds the old `meta.json` still finds its shards, because a sync deletes only the generations older than the previous one. Sessions share the mirror, so two syncs can overlap. The last `meta.json` wins, and the other sync's work is lost. A reader that finds a shard missing treats the mirror as absent, and a sync rebuilds it.
4. **A sync is all or nothing.** Any failure leaves the old mirror untouched. A ranking tool then answers from the old mirror with a stale line that names the reason. A project with no mirror and a failed sync shows as unavailable, with its reason. The tool fails only when every project is unavailable.
5. **A record keeps `level` and `category`.** The search reply carries `issuetype.hierarchyLevel` and `status.statusCategory`, as `jw-review.jq` reads them. A reply with no level falls back to the cached issue types of the project. Smoke check 5 confirms the live reply carries both.
6. **A record keeps at most 4,000 characters of description and a `truncated` flag.** `chain_context` fetches an ancestor live when its record is truncated, so a cap never hides a KPI section.
7. **Similarity is a ratio.** A raw BM25 score is not comparable across queries. `similarity` is the score divided by the score that a document made of the query text alone would get. It is at most 1. Thresholds apply to `similarity`. A query keeps its 24 highest-idf terms, so `similarity` does not depend on how long the query is.
8. **Settings sit under `mirror` in the merged config.** Local wins, unlike `hierarchy`, because each person owns a mirror. Defaults: `max_age_hours` 12, `similar_threshold` 0.5, `superseded_after_days` 180, `superseded_threshold` 0.6. The owner can tune them after live use.
9. **Every ranking tool takes `refresh: true`.** The plan adds no `mirror_sync` tool and no full-resync flag. To rebuild, delete the project's mirror directory.
10. **No status line entry.** The spec leaves it open, and every answer already shows the sync time.
11. **A sub-task has no candidates.** `parent_candidates` refuses a sub-task, whose parent type is fixed. For any other issue, candidates sit exactly one level above it.
12. **`chain_context` takes `include_self`.** A skill that judges an orphan against a candidate container needs the candidate's own sections.
13. **Skills fall back.** `jira-align` and `jira-groom` keep their manual path when the tool is missing or fails. `jira-create` and `jira-hierarchy-review` skip their new step with one line. `jira-groom` lists candidates and judges nothing, so it reads `parent_candidates` only. The spec also names `chain_context` for it.
14. **Overlap hints stay out of `plan.json`.** The spec gives the review no new finding code. `jira-hierarchy-review` prints the hints in its own report only.
15. **Recorded script replies stay the rule.** The recorder writes the replies of `jw-config.sh mirror` and `jw-sections.sh` into `fixtures.ts`, and the contract test diffs it in CI.
16. **No ADR.** The decision is easy to reverse. Task 11 records the reasons in `CLAUDE.md`.
17. **Three live facts are unverified.** Smoke check 5 tests them. First, the search node carries `hierarchyLevel` and `statusCategory`. Second, `getJiraIssue` returns `{ key, fields }`. Third, a first sync of a large project ends inside the tool-call limit.
18. **The executor calibrates the thresholds at Task 9, without stopping.** The defaults in decision 8 are guesses. Task 9 runs the tools on the live DEMO mirror, reads the summaries, picks defaults, and ledgers a ruling with the counts. A model judges "real overlap", so the owner can overrule the pick in the `mirror` settings.
19. **The incremental overlap is two days.** The spec says one day. Jira reads a JQL date in the viewer's time zone. A timestamp keeps the zone of the site. The two can differ by 26 hours. Two days cost a few extra rows per sync.
20. **A section prints at most 1,500 characters.** `chain_context` cuts a longer section and says so. The cut keeps the text exact, and it bounds the answer for a deep chain.
21. **`similar_issues` searches recent work by default.** A done issue resolved in the last 90 days competes with the open ones, and a done hit shows its status. The window matches `recent_closed` in the hierarchy review. Records carry `resolved` for this.
22. **Out of scope:** embeddings, `editJiraIssue` coverage, KPI ids, a background sync, and a shared mirror across people.

## Review Focus

The spec implies these failure modes. Each has a test in the task that owns the code.

1. A stale mirror must never look fresh. Every answer shows the sync time. A failed refresh shows a stale line with its reason and the old time. (Tasks 5, 6)
2. A partial sync must never replace a good mirror. A dropped page, a repeated cursor, or a count mismatch keeps the old one. (Tasks 4, 5)
3. A large mirror must not overrun the 10 s hook budget. Parsing and ranking 5,000 records, and a scan over many old issues, have timing tests. (Tasks 2, 6, 9)
4. A missing connector, a corrupt mirror, or an unreadable shard must report its reason. It must never read as "no similar issues". A project that cannot sync shows as unavailable, and the answer says what it leaves out. An empty project with a clean count is a real mirror of zero. (Tasks 4, 5, 6)
5. A deleted or moved issue must not linger in ranked answers. A sync in one session must not break a reader in another. (Tasks 4, 5)

## File map

| Path (under `plugins/jira-workflow/` unless noted) | Responsibility                                                                               |
| -------------------------------------------------- | -------------------------------------------------------------------------------------------- |
| `hooks/lib/paging.ts`                              | The count, page, and cursor loop. Moved out of `review-fetch.ts`.                            |
| `hooks/lib/text.ts`                                | Description to plain text. Tokenizer.                                                        |
| `hooks/lib/bm25.ts`                                | Index and ranking. Pure.                                                                     |
| `hooks/lib/mirror.ts`                              | Record shape, shards, generations, the user-level path, read and write of the mirror.        |
| `hooks/lib/script.ts`                              | `Ctx` gains `env`.                                                                           |
| `hooks/lib/sync.ts`                                | Full sync, incremental sync, and the count reconcile of one project.                         |
| `hooks/lib/corpus.ts`                              | Loads the mirrors, refreshes old ones, builds the answer header, and fetches one issue live. |
| `hooks/lib/similar.ts`                             | `similar_issues`.                                                                            |
| `hooks/lib/parents.ts`                             | `parent_candidates`.                                                                         |
| `hooks/lib/chain.ts`                               | `chain_context`.                                                                             |
| `hooks/lib/superseded.ts`                          | `superseded_scan`.                                                                           |
| `hooks/register.ts`                                | Registers the four tools.                                                                    |
| `scripts/jw-config.sh`                             | New `mirror` command.                                                                        |
| `scripts/jw-sections.sh`                           | Prints the sections of a plain description as JSON.                                          |
| `scripts/tests/mirror-wiring-test.sh`              | Pins the skill text of Task 10.                                                              |
| `dev/jira-workflow/smoke-mod.sh` (repo root)       | Gains check 5 and the checks of the three tools.                                             |

---

### Task 1: Extract the paging loop

**Files:**
- Create: `plugins/jira-workflow/hooks/lib/paging.ts`
- Modify: `plugins/jira-workflow/hooks/lib/review-fetch.ts`

**Interfaces:**
- Produces, moved with no change of behavior: `Plan`, `Saved`, `State`, `Stop`, `EMPTY_PAGE`, `parseJson`, `planLines`, `countOf`, `paginateStep`, `cursorsOf`, and `fetchQuery`. Export the types, `Stop`, `parseJson`, `planLines`, `countOf`, and `fetchQuery`.

```ts
export async function countOf($: Ctx, cloudId: string, line: Plan, net: Net): Promise<number>
export async function fetchQuery($: Ctx, cloudId: string, line: Plan, net: Net, st: State): Promise<void>
```

This is a refactor. `review-fetch.test.ts` and `guard.test.ts` are its tests, and no new test is due.

- [ ] **Step 1: Run** `claude plugin test plugins/jira-workflow`. Write the pass count in the ledger. Expected: all pass.
- [ ] **Step 2: Move** the listed items to `paging.ts`. `review-fetch.ts` imports them. Change nothing else.
- [ ] **Step 3: Run** the test command again, then `claude plugin validate plugins/jira-workflow`. Expected: the same pass count, and validation passes.
- [ ] **Step 4: Commit** `refactor(jira-workflow): move the paging loop out of review_fetch`.

---

### Task 2: Text and BM25

**Files:**
- Create: `plugins/jira-workflow/hooks/lib/text.ts`, `text.test.ts`, `bm25.ts`, `bm25.test.ts`

**Interfaces:**
- Produces:

```ts
// text.ts
export function plain(description: unknown): string
export function tokens(text: string): string[]
// bm25.ts
export type Doc = { id: string; summary: string; body: string }
export type Hit = { id: string; score: number; similarity: number; matched: string[] }
export type Index
export function buildIndex(docs: readonly Doc[]): Index
export function rank(
  index: Index, query: string,
  opts?: { limit?: number; accept?: (id: string) => boolean; maxTerms?: number },
): Hit[]
```

- `plain` returns a string as is, and `null` or `undefined` as `''`. For an Atlassian Document Format object it returns text with a newline after each block (`paragraph`, `heading`, `listItem`, `codeBlock`, `tableCell`, `tableHeader`, `rule`).
  - `hardBreak` is a newline, `mention` is `attrs.text`, and `inlineCard` is `attrs.url`. This is the `adf_text` of `scripts/jw-sections.jq`.
  - Any other value is `''`.
- `tokens` lower-cases the text and splits on anything outside `[a-z0-9]`. It keeps an issue key such as `DEMO-123` whole, lower-cased. Order and duplicates stay.
  - It drops tokens shorter than 2 characters.
  - It drops the stopwords `the a an and or of to in on for with is are be this that it as at by from we you not`.
  - It drops a trailing `s` from a token longer than 3 characters that does not end in `ss`, `us`, or `is`.
- BM25 uses `k1 = 1.2` and `b = 0.75`. A summary token counts 3 times in term frequency and in document length. `rank` returns hits sorted by score descending, then `id` ascending. It returns only documents that share a term with the query. `similarity` is the score divided by the score of a document made of the kept query terms alone, capped at 1. That document has the same idf and the same average length. `matched` holds at most 5 query terms of the document, by score contribution, ties alphabetical. `rank` keeps the 24 highest-idf distinct terms of the query, ties alphabetical. `maxTerms` changes that number. The score, `matched`, and `similarity` use only the kept terms.

- [ ] **Step 1: Write the failing tests.** `text.test.ts`: `plain` of an ADF paragraph pair gives two lines; `plain(null)` is `''`; `tokens('Fix DEMO-123 routes')` equals `['fix', 'demo-123', 'route']`; `status` stays `status`; stopwords and one-letter tokens drop. `bm25.test.ts` uses a hand-built corpus of five documents, with the expected order worked out by hand before the code exists:
  - a document with the query's rare term outranks one with a common term;
  - a summary hit outranks a body hit of the same term;
  - the same input twice gives the same order, and equal scores order by `id`;
  - a document equal to the query has `similarity` 1, and a document with no shared term is absent;
  - a query of 100 terms that holds the 5 distinctive terms of a short document gives that document a `similarity` of 0.9 or more;
  - `matched` caps at 5 and names the shared terms;
  - a key token in the query finds a document that names that key;
  - `accept` filters, `limit` caps, an empty query returns `[]` and never throws;
  - timing: `buildIndex` over 5,000 generated documents of 120 words, then 20 `rank` calls, ends in under 1,500 ms.
- [ ] **Step 2: Run** `claude plugin test plugins/jira-workflow`. Expected: FAIL, because the modules do not exist.
- [ ] **Step 3: Implement** `text.ts` and `bm25.ts` as specified above.
- [ ] **Step 4: Run** the test command. Expected: PASS. A scratch mod measured this on 2026-11-12 under `claude plugin test`. Indexing 5,000 documents of 120 words took 0.2 s, and 20 queries took 16 ms. The limit has a wide margin. If the timing test still fails, stop and write a ruling in the ledger. The fallback is to store each record's token counts at sync time in Task 4, and to rank from those.
- [ ] **Step 5: Commit** `feat(jira-workflow): add text tokens and BM25 ranking for the mirror`.

---

### Task 3: Mirror settings

**Files:**
- Modify: `plugins/jira-workflow/scripts/jw-config.sh`, `plugins/jira-workflow/scripts/tests/jw-config-test.sh`, `plugins/jira-workflow/scripts/tests/record-review-fixtures.sh`, `plugins/jira-workflow/hooks/lib/fixtures.ts`, `plugins/jira-workflow/references/helper-scripts.md`, `plugins/jira-workflow/settings.example.md`

**Interfaces:**
- Produces: `jw-config.sh mirror` prints compact JSON with sorted keys:
  `{"max_age_hours":12,"similar_threshold":0.5,"superseded_after_days":180,"superseded_threshold":0.6}`.
  It reads the `mirror` object of the merged config, so local wins by key. Defaults fill the gaps. A null value counts as unset. An unknown key in the block is ignored.
- Exit 2 names the file and the key in three cases. The first is a non-object `mirror`. The second is a `max_age_hours` or `superseded_after_days` that is not a number above 0. The third is a threshold outside the range above 0 up to 1.
- Records the reply as `configMirror: Run` in `fixtures.ts`.

- [ ] **Step 1: Write the failing tests** in `jw-config-test.sh`, in its style:
  - the defaults with no block;
  - a shared override, and a local override that wins;
  - a null that means unset;
  - a non-object block exits 2 and names `mirror`;
  - `similar_threshold` 0 and 1.5 exit 2, and `max_age_hours` 0 exits 2;
  - an unknown key does not change the output.
- [ ] **Step 2: Run** `bash plugins/jira-workflow/scripts/tests/jw-config-test.sh`. Expected: the new cases FAIL.
- [ ] **Step 3: Implement** the `mirror` command and update the `Usage:` comment. Follow the `hierarchy` command for validation and error text.
- [ ] **Step 4: Run** the test file. Expected: PASS.
- [ ] **Step 5: Record the fixture.** The recorder runs only `jw-review.sh` today, so add a wrapper that runs `jw-config.sh` in its temp directory. Add `configMirror` and regenerate `fixtures.ts`. Run `bash plugins/jira-workflow/scripts/tests/review-fetch-contract-test.sh`. Expected: PASS, with only the new constant added to `fixtures.ts`.
- [ ] **Step 6: Document** the command in `helper-scripts.md` and the four keys in `settings.example.md`, with their defaults. Say that a local file can override them. Run the STE linter on both files and `format-md-tables` on any table you edit.
- [ ] **Step 7: Commit** `feat(jira-workflow): add the mirror settings`.

---

### Task 4: The mirror store

**Files:**
- Create: `plugins/jira-workflow/hooks/lib/mirror.ts`, `mirror.test.ts`
- Modify: `plugins/jira-workflow/hooks/lib/script.ts` (`Ctx` gains `'env'`)

**Interfaces:**
- Consumes: `plain` (Task 2).
- Produces:

```ts
// mirror.ts
export type Category = 'new' | 'indeterminate' | 'done' | null
export type MirrorRecord = {
  key: string; project: string; type: string; level: number; status: string; category: Category
  resolution: string | null; resolved: string | null; summary: string; description: string; truncated: boolean
  labels: string[]; parent: string | null; created: string | null; updated: string | null
}
export const SCHEMA = 1
export type MirrorMeta = {
  schema: number; project: string; generation: string; syncedAt: string; watermark: string | null
  count: number; shards: string[]; mode: 'full' | 'incremental'; fetched: number
}
export const DESCRIPTION_CAP = 4000
export const SHARD_BYTES = 900 * 1024
export const MIRROR_SUBDIR = 'jira-workflow/mirror'
export async function mirrorDir($: Ctx, cloudId: string, project: string): Promise<string>
export function toRecord(node: unknown, project: string, levels: ReadonlyMap<string, number>): MirrorRecord
export function packShards(records: readonly MirrorRecord[]): string[]
export async function readMirror($: Ctx, cloudId: string, project: string):
  Promise<{ meta: MirrorMeta; records: MirrorRecord[] } | undefined>
export async function writeMirror(
  $: Ctx, cloudId: string, project: string, records: readonly MirrorRecord[],
  meta: { now: number; watermark: string | null; mode: 'full' | 'incremental'; fetched: number },
): Promise<MirrorMeta>
```

- `toRecord` reads these fields:
  - `key`, `fields.summary`, `fields.resolution.name`, `fields.resolutiondate` as `resolved`, `fields.issuetype.name`, `fields.labels`, `fields.parent.key`, `fields.created`, and `fields.updated`;
  - `fields.status.name`, and `statusCategory.key` as the category. It falls back to the category name, then to a status named Done, as `cat` in `jw-review.jq` does, else `null`;
  - `fields.issuetype.hierarchyLevel` as the level. It falls back to `levels.get(type)`, and no level throws `ConnectorError('tool_error', …)`;
  - `plain(fields.description)`, cut to `DESCRIPTION_CAP` characters, with `truncated` set when it was cut.
- `mirrorDir` returns `<config dir>/jira-workflow/mirror/<cloudId>/<project>`. The config dir is `CLAUDE_CONFIG_DIR` when it is set and not empty, else `HOME` plus `/.claude`. With neither set it throws `cannot find the Claude config directory: HOME and CLAUDE_CONFIG_DIR are unset`.
- `packShards` sorts by the number in the key, then fills each shard up to `SHARD_BYTES` of UTF-8. One record per line.
- `writeMirror` reads the previous `meta.json` first, when one parses. It then writes in this order:
  1. The shards `g<generation>-<n>.jsonl`.
  2. `meta.json`.
  3. A `rm -f` of every shard file in the project directory that neither the new `meta.shards` nor the previous one names.

  The generation is `String(meta.now)`, and `syncedAt` is its ISO time.
- `writeMirror` sets `meta.schema` to `SCHEMA`. A later release that changes the record shape raises it, and an old mirror then reads as absent and rebuilds.
- `readMirror` returns `undefined` when `meta.json` is absent, or when its `schema` differs from `SCHEMA`. It throws when `meta.json` does not parse, when a listed shard is missing or does not parse, or when the record count differs from `meta.count`. A corrupt mirror never reads as an empty one.

- [ ] **Step 1: Write the failing tests** with `fakeCtx` over a map-backed `fs` and a `process` that records `rm`.
  - `toRecord`: a full node maps every field. A null description is `''`, and an ADF description flattens. A description over the cap is cut and `truncated`. A missing `hierarchyLevel` uses the `levels` map. An unknown type with no level throws. A category falls back to the status name.
  - `packShards`: 3,000 records of 1 KB hold every record exactly once. Each shard is under `SHARD_BYTES` in UTF-8 bytes (use multi-byte text). The order follows the key number.
  - `mirrorDir`: `CLAUDE_CONFIG_DIR` wins, `HOME` plus `/.claude` is the fallback, and neither set throws.
  - `writeMirror` and `readMirror`: a round trip works, and the files sit under the cloud ID and project. The write order puts `meta.json` after every shard.
  - After two writes the first generation still reads. After a third write it is gone and the second stays.
  - When the `meta.json` write rejects, `readMirror` still returns the old mirror. A missing meta and a meta with another `schema` are `undefined`. A corrupt meta, a missing shard, and a count mismatch each throw.
- [ ] **Step 2: Run** `claude plugin test plugins/jira-workflow`. Expected: FAIL.
- [ ] **Step 3: Implement** `mirror.ts` and the `Ctx` change. Spell each environment variable name as a string literal.
- [ ] **Step 4: Run** the test command. Expected: PASS.
- [ ] **Step 5: Commit** `feat(jira-workflow): store the Jira mirror as shards`.

---

### Task 5: Sync

**Files:**
- Create: `plugins/jira-workflow/hooks/lib/sync.ts`, `sync.test.ts`

**Interfaces:**
- Consumes: `countOf`, `fetchQuery`, `Stop`, `State` (Task 1); `toRecord`, `readMirror`, `writeMirror` (Task 4); `issueTypes` (phase 1).
- Produces:

```ts
export class SyncError extends Error { constructor(readonly reason: string, message: string) }
export type SyncResult = { meta: MirrorMeta; added: number; dropped: number }
export async function syncProject(
  $: Ctx, cloudId: string, project: string, net: Net,
): Promise<SyncResult>
```

- The fields of every search are `summary`, `status`, `issuetype`, `parent`, `labels`, `description`, `created`, `updated`, `resolution`, and `resolutiondate`, with `maxResults: 50`.
- A project with no readable mirror syncs in full with `project = "P" ORDER BY key ASC`. Otherwise it syncs incrementally with `project = "P" AND updated >= "YYYY-MM-DD" ORDER BY key ASC`. The date is two days before the date of the watermark, which is the latest `updated` of the old mirror. Two days cover the 26 hours that two time zones can differ by. An incremental sync replaces records by key.
- After each sync, compare the server count of `project = "P"` with the merged count. A difference runs one reconcile. It lists every key (`fields: ['summary']`) and fetches the missing keys with `key in (…)` in chunks of 50. It drops the keys that the server no longer lists. A difference that remains throws `SyncError('count_mismatch', 'server N, mirror M')`.
- Pages go to a `mktemp -d` work directory. The sync removes it with `rm -rf` only when its last path segment matches `^tmp\.[A-Za-z0-9]+$`.
- A `Stop` from the paging loop becomes `SyncError('paging: <reason>', …)`. A `ConnectorError` passes through. Any throw happens before `writeMirror`, so the old mirror stays.

- [ ] **Step 1: Write the failing tests** with the fakes of `review-fetch.test.ts` (`fakeProcess`, `fakeCtx`) and the recorded `paginate*` replies. Extract the shared `world` parts into `hooks/lib/paging-world.ts` if the two files need most of them. A test-only file like `engine-world.ts` is fine.
  - The first sync lists the whole project: the JQL, the fields, and `maxResults` are exact, `meta.mode` is `full`, and the mirror holds every node.
  - The next sync is incremental. With a watermark of `2026-11-10T00:30:00.000+0000` the JQL holds `updated >= "2026-11-08"`. A changed issue replaces its record by key, an unchanged one stays, and none appears twice.
  - A count mismatch reconciles: the missing issue is fetched with `key in (…)`, a deleted key is dropped, and the result is `added: 1, dropped: 1` with equal counts.
  - A mismatch that remains throws `count_mismatch`, and the old mirror reads back unchanged.
  - A repeated cursor (the recorded `paginateCursorRepeat`) throws `paging: cursor_repeat`, and the old mirror stays.
  - A connector that rejects throws `ConnectorError`, and the old mirror stays.
  - A server count of 0 writes a mirror of zero records.
  - The sync removes its work directory with `rm -rf`, and never removes a path that fails the pattern.
- [ ] **Step 2: Run** `claude plugin test plugins/jira-workflow`. Expected: FAIL.
- [ ] **Step 3: Implement** `syncProject` as specified above.
- [ ] **Step 4: Run** the test command. Expected: PASS.
- [ ] **Step 5: Commit** `feat(jira-workflow): sync a Jira project into the mirror`.

---

### Task 6: Corpus loading and `similar_issues`

**Files:**
- Create: `plugins/jira-workflow/hooks/lib/corpus.ts`, `corpus.test.ts`, `similar.ts`, `similar.test.ts`
- Modify: `plugins/jira-workflow/hooks/register.ts`, `plugins/jira-workflow/hooks/lib/tools.test.ts`, `dev/jira-workflow/smoke-mod.sh`

**Interfaces:**
- Consumes: `syncProject`, `readMirror`, `buildIndex`, `rank`, `configMirror` (Tasks 2 to 5).
- Produces:

```ts
// corpus.ts
export type MirrorSettings = {
  max_age_hours: number; similar_threshold: number
  superseded_after_days: number; superseded_threshold: number
}
export type Corpus = {
  records: MirrorRecord[]; header: string[]; settings: MirrorSettings; now: number
  unavailable: { project: string; reason: string }[]
}
export const CAVEAT = 'Ranking is text similarity, not judgment.'
export async function loadCorpus($: Ctx, input: { refresh?: boolean }, net: Net): Promise<Corpus>
export async function liveIssue($: Ctx, key: string, net: Net): Promise<MirrorRecord>
export function docsOf(records: readonly MirrorRecord[]): Doc[]
// similar.ts
export const RECENT_DAYS = 90
export function rankSimilar(records: readonly MirrorRecord[], query: string, o: {
  scope: 'open' | 'recent' | 'all'; now: number; project?: string; exclude?: string; limit: number }): Hit[]
export const SIMILAR_SPEC: ToolSpec
export async function similarIssuesTool($: Ctx, input: Record<string, unknown>, net: Net): Promise<string>
```

- `loadCorpus` resolves the cloud ID with `resolveCloudId`. It reads the projects from `jw-config.sh get jira_projects` (one per line) and the settings from `jw-config.sh mirror`. For each project it reads the mirror. It runs `syncProject` when no mirror exists, when `refresh` is true, or when the age passes `max_age_hours`.
  - A sync that runs shows `$.ui.toast('jira-workflow: syncing the <PROJECT> mirror')` first, because a first sync takes tens of seconds.
  - A failed sync with an old mirror adds the stale line `Mirror DEMO is stale: <reason>. Showing the sync of <ISO time>, <age> ago.` and goes on.
  - A failed sync with no mirror marks the project unavailable. Its header line reads `Mirror X: unavailable: <reason>`, and the records of the other projects still come back. The header says which projects the answer leaves out.
  - The tool throws only when no project has a mirror. The message carries every reason.
  - The header holds one line per project, `Mirror DEMO: 1,950 issues, synced <ISO time>, <age> ago.`, then `CAVEAT`. Age reads `N h` under 48 hours and `N d` after.
- `liveIssue` resolves the cloud ID with `resolveCloudId`. It calls `getJiraIssue` with `issueIdOrKey` and the sync fields, and runs the reply through `toRecord`. A reply that is not `{ key, fields }` throws `ConnectorError('tool_error', …)`.
- `docsOf` makes one `Doc` per record. For a record with `level` 1 or more, `body` adds the summaries of its children.
- `similar_issues` takes `text` or `key` (exactly one), `scope` (`recent` by default, or `open`, or `all`), `project`, `limit` (8 by default), and `refresh`. The scope `open` keeps records whose `category` is not `done`. The scope `recent` also keeps a done record whose `resolved` falls within `RECENT_DAYS` days before `now`, and a done record with no `resolved` is out. The scope `all` keeps every record. A key comes from the mirror, or from `liveIssue`, and is left out of its own results. The answer holds the header, `Query: …`, then per hit `N. KEY [Type · Status · created N d ago · updated N d ago] similarity 0.62 (matched: a, b)` and the summary on the next line. A line `At or above the threshold (0.5): KEY, KEY` or `None at or above the threshold (0.5).` follows. No shared term prints `No issue shares a term with the query.` after the header.

- [ ] **Step 1: Write the failing tests.**
  - `corpus.test.ts`: a fresh mirror makes no Jira call and no toast, and the cloud ID names its directory. A sync shows the toast. An old mirror syncs, and `refresh` syncs. A failed sync with an old mirror gives a stale line and still returns records. A failed sync with no mirror marks that project unavailable and returns the others. When every project is unavailable it throws with every reason. An unreadable mirror syncs in full. The header shows each sync time and ends with `CAVEAT`. `docsOf` adds child summaries to a container only.
  - `similar.test.ts`: the order and the line format. The `scope` filters. In `recent`, a done record resolved 89 days ago is in, one resolved 91 days ago is out, and one with no `resolved` is out. The `project` filter. A key excludes itself. A key outside the mirror calls `getJiraIssue`. A failing `getJiraIssue` is an error and never an empty list. Both or neither of `text` and `key` throws. The threshold line.
  - `tools.test.ts`: the tool is registered, and its result is an array of text blocks.
  - Timing: loading and ranking a 5,000-record mirror (JSON in a faked `fs`) ends in under 3,000 ms.
- [ ] **Step 2: Run** `claude plugin test plugins/jira-workflow`. Expected: FAIL.
- [ ] **Step 3: Implement** both modules and register `similar_issues` in `register.ts`. Add its spec to `registerTools`. Add a `tool.call` hook on `mcp__jira-workflow__similar_issues` in the `serve` pattern of the other tools.
- [ ] **Step 4: Run** the test command, then `claude plugin validate plugins/jira-workflow`. Expected: both pass.
- [ ] **Step 5: Add smoke check 5** to `dev/jira-workflow/smoke-mod.sh`, in its style, and update the header comment. The run calls `similar_issues` with a short text and `refresh: true`. It grades on what the run left behind. The mirror directory is `${CLAUDE_CONFIG_DIR:-$HOME/.claude}/jira-workflow/mirror/<cloudId>/PROJECT`, with the cloud ID from the cache file of check 1:
  - the tool result holds `text similarity, not judgment` and a `Mirror PROJECT:` line;
  - `meta.json` has `count` above 0, and a record shows a `level` and a `category`;
  - a second run with `refresh: true` leaves `mode` `incremental` and `fetched` below `count`.

  The check never deletes a mirror, because the directory is the owner's real one. When the directory is absent before the run, the first run must leave `mode` `full`, and the check prints its time. Otherwise it prints `full sync not exercised; delete <dir> to test it`.
- [ ] **Step 6: Run** `bash dev/jira-workflow/smoke-mod.sh DEMO`. Expected: all checks pass. Write the first-sync time in the ledger. If the engine cuts the call, or a live fact of decision 17 fails, stop and write a ruling.
- [ ] **Step 7: Commit** `feat(jira-workflow): add the similar_issues tool and the mirror loader`.

---

### Task 7: `parent_candidates`

**Files:**
- Create: `plugins/jira-workflow/hooks/lib/parents.ts`, `parents.test.ts`
- Modify: `plugins/jira-workflow/hooks/register.ts`, `plugins/jira-workflow/hooks/lib/tools.test.ts`, `dev/jira-workflow/smoke-mod.sh`

**Interfaces:**
- Consumes: `loadCorpus`, `liveIssue`, `docsOf`, `CAVEAT` (Task 6), `rank` (Task 2).
- Produces:

```ts
export type Parents = { candidates: Hit[]; total: number; current: { key: string; rank: number | null; similarity: number | null; why: string | null } | null }
export function rankParents(records: readonly MirrorRecord[], issue: MirrorRecord, limit: number): Parents
export const PARENT_CANDIDATES_SPEC: ToolSpec
export async function parentCandidatesTool($: Ctx, input: Record<string, unknown>, net: Net): Promise<string>
```

- Input is `key`, `limit` (10 by default), and `refresh`.
- A candidate is an open record (`category` not `done`) of any mirrored project, at `level` equal to the issue's `level + 1`. The issue itself is left out. The query is the issue's summary and description, and the documents come from `docsOf`, so a container carries its children's text.
- The issue comes from the mirror, or from `liveIssue`. A sub-task (`level` below 0) throws the error `a sub-task has a fixed parent type; no container candidates`. With no open record at the level above, the answer says `No open issue sits at level N in the mirrored projects.` after the header.
- The line `Current parent: KEY, rank R of T, similarity 0.21` shows the current parent. Its `why` replaces the rank when the parent is not ranked: `closed`, `not at level N`, or `not in the mirror`. `none` shows when the issue has no parent. The rank counts over every candidate, and `limit` cuts only the display.

- [ ] **Step 1: Write the failing tests** on `rankParents` with plain arrays:
  - candidates exclude closed records, the wrong level, and the issue itself, and include a record of another project;
  - an epic whose child summary holds the issue's rare term outranks an epic with none;
  - the current parent shows its rank, a closed parent shows `closed`, and a parent outside the mirror shows `not in the mirror`.

  On the tool: a sub-task is refused, and a top-level issue gets the "no open issue" line. An issue outside the mirror calls `getJiraIssue`, and a failing live call is an error with the reason. The result is an array of text blocks.
- [ ] **Step 2: Run** `claude plugin test plugins/jira-workflow`. Expected: FAIL.
- [ ] **Step 3: Implement** `parents.ts` and register the tool as in Task 6.
- [ ] **Step 4: Run** the test command and `claude plugin validate plugins/jira-workflow`. Expected: both pass.
- [ ] **Step 5: Extend the smoke script** with check 6. The tool, given a story of PROJECT that has a parent, prints a `Current parent:` line. The check takes the story from the shards of `meta.json`: the first record with a non-null `parent` and a `level` of 0. It fails when none exists. Run `bash dev/jira-workflow/smoke-mod.sh DEMO`. Expected: PASS.
- [ ] **Step 6: Commit** `feat(jira-workflow): add the parent_candidates tool`.

---

### Task 8: `chain_context` and `jw-sections.sh`

**Files:**
- Create: `plugins/jira-workflow/scripts/jw-sections.sh`, `plugins/jira-workflow/scripts/tests/jw-sections-test.sh`, `plugins/jira-workflow/hooks/lib/chain.ts`, `chain.test.ts`
- Modify: `plugins/jira-workflow/hooks/register.ts`, `plugins/jira-workflow/hooks/lib/tools.test.ts`, `plugins/jira-workflow/scripts/tests/record-review-fixtures.sh`, `plugins/jira-workflow/hooks/lib/fixtures.ts`, `plugins/jira-workflow/references/helper-scripts.md`, `dev/jira-workflow/smoke-mod.sh`

**Interfaces:**
- Consumes: `loadCorpus`, `liveIssue`, `CAVEAT` (Task 6); `plain` (Task 2); `jw-config.sh hierarchy` (existing).
- Produces:
  - `jw-sections.sh` reads a plain description on stdin and prints the sections as compact JSON with sorted keys, through `sections` in `jw-sections.jq`. Empty input prints `{}`. An argument exits 2.
  - `sectionsOk: Run` in `fixtures.ts`.

```ts
export const CHAIN_CONTEXT_SPEC: ToolSpec
export async function chainContextTool($: Ctx, input: Record<string, unknown>, net: Net): Promise<string>
```

- Input is `key`, `include_self` (false by default), and `refresh`.
- The tool walks the `parent` links up from the issue. An ancestor comes from the mirror, unless its record is `truncated` or absent. Then `liveIssue` fetches it. The walk stops at no parent, at a repeated key, and after 6 ancestors, and it says why when it stops early. A live fetch that fails prints `KEY (unavailable: <reason>)` and ends the walk. It never drops the ancestor silently.
- For each ancestor, the tool runs `jw-sections.sh` on its plain description. It prints the sections that `required_sections` of `jw-config.sh hierarchy` names for its type, or for `*` when the type has no entry. A required section that the description lacks prints `(not in the description)`.
  - The line for an ancestor is `KEY Type "Summary" [Status] (source: mirror|live)`. The sections follow, indented, as `purpose: …`.
  - A section over 1,500 characters is cut there and ends with `(cut; the issue holds N more characters)`.
  - With `include_self` the issue gets the same treatment first. Without it the issue prints one line and no sections.
  - After the header, the answer says `Quote these lines exactly. They are the text of the issue, not a judgment.`

- [ ] **Step 1: Write the failing shell test** `jw-sections-test.sh`, in the style of the other tests (source `align-lib.sh`):
  - a description with Purpose and KPIs headings prints both keys;
  - a label on its own line works, and an unknown heading ends a section;
  - empty stdin prints `{}`, and an argument exits 2;
  - the output keys are sorted.
- [ ] **Step 2: Run** it. Expected: FAIL, because the script does not exist.
- [ ] **Step 3: Implement** `jw-sections.sh` with `jq -S -c -R -s -L "$SCRIPT_DIR"` and `include "jw-sections"; sections`. Run the test. Expected: PASS. Document the script in `helper-scripts.md`, and lint that file.
- [ ] **Step 4: Record the fixture.** Add `sectionsOk` to the recorder with a wrapper for `jw-sections.sh`, regenerate `fixtures.ts`, and run `bash plugins/jira-workflow/scripts/tests/review-fetch-contract-test.sh`. Expected: PASS.
- [ ] **Step 5: Write the failing mod tests** in `chain.test.ts`:
  - an ancestor from the mirror makes no Jira call;
  - a truncated record and an unmirrored ancestor each call `getJiraIssue`;
  - a missing required section prints `(not in the description)`, and a type with no entry uses `*`;
  - a section of 2,000 characters is cut at 1,500 with the `(cut; …)` note;
  - `include_self` prints the issue's own sections;
  - a parent cycle and a chain of 7 stop with a stated reason;
  - a failing live fetch prints `unavailable` with the reason and ends the walk;
  - a Jira description in ADF form gives the same sections as its text;
  - the result is an array of text blocks.
- [ ] **Step 6: Run** `claude plugin test plugins/jira-workflow`. Expected: FAIL. Then **implement** `chain.ts`, register the tool as in Task 6, and run the test command and `claude plugin validate`. Expected: PASS.
- [ ] **Step 7: Extend the smoke script** with check 7. `chain_context` for a story with a parent prints at least one ancestor line with `(source:`. Run `bash dev/jira-workflow/smoke-mod.sh DEMO`. Expected: PASS.
- [ ] **Step 8: Commit** `feat(jira-workflow): add the chain_context tool and a section script`.

---

### Task 9: `superseded_scan`

**Files:**
- Create: `plugins/jira-workflow/hooks/lib/superseded.ts`, `superseded.test.ts`
- Modify: `plugins/jira-workflow/hooks/register.ts`, `plugins/jira-workflow/hooks/lib/tools.test.ts`, `dev/jira-workflow/smoke-mod.sh`
- Modify, only when step 6 changes a default: `plugins/jira-workflow/scripts/jw-config.sh`, `scripts/tests/jw-config-test.sh`, `settings.example.md`, `hooks/lib/fixtures.ts`

**Interfaces:**
- Consumes: `loadCorpus`, `docsOf`, `CAVEAT` (Task 6); `buildIndex`, `rank` (Task 2).
- Produces:

```ts
export type Pair = { old: string; newer: string; similarity: number; matched: string[] }
export function findSuperseded(records: readonly MirrorRecord[], o: {
  project: string; now: number; afterDays: number; threshold: number; limit: number }): Pair[]
export const SUPERSEDED_SPEC: ToolSpec
export async function supersededScanTool($: Ctx, input: Record<string, unknown>, net: Net): Promise<string>
```

- Input is `project`, `limit` (20 by default), and `refresh`. A named project that is unavailable ends the tool in an error with its reason.
- An old issue is an open record of the project whose `updated` (else `created`) is more than `afterDays` days before `now`. A newer issue is any record of any mirrored project, open or done, with a later `created`. Each old issue queries with its summary and description, which `rank` caps at its default 24 terms. It keeps its single best newer issue, and only when `similarity` reaches `threshold`. Pairs sort by `similarity` descending, then by the old key, and `limit` cuts them.
- The answer holds the header, then `Hints only. Each pair shares text. A person decides whether one supersedes the other.`, then per pair `OLD [Status · updated N d ago] summary` and `-> NEWER [Status · created N d ago] similarity 0.71 (matched: a, b)` with its summary. No pair prints `No old open issue has a close newer match.`

- [ ] **Step 1: Write the failing tests** on `findSuperseded` with plain arrays:
  - a recent old issue and a done old issue are excluded;
  - a newer issue that was created earlier is excluded;
  - the threshold is exact, so a pair at the threshold stays;
  - one best newer issue per old issue, and a done newer issue is allowed and shows its status;
  - the order and `limit`, and the same input gives the same output twice;
  - timing: 1,000 old issues in a 5,000-record corpus end in under 4,000 ms.

  On the tool: a project with no old issue gets the "No old open issue" line. An unavailable project is an error with its reason. The result is an array of text blocks.
- [ ] **Step 2: Run** `claude plugin test plugins/jira-workflow`. Expected: FAIL.
- [ ] **Step 3: Implement** `superseded.ts` and register the tool as in Task 6.
- [ ] **Step 4: Run** the test command and `claude plugin validate plugins/jira-workflow`. Expected: both pass.
- [ ] **Step 5: Extend the smoke script** with check 8: `superseded_scan` for PROJECT returns with the `Hints only` line and ends without an engine error. Run `bash dev/jira-workflow/smoke-mod.sh DEMO`. Expected: PASS. Write the run time in the ledger.
- [ ] **Step 6: Calibrate the thresholds** on the live DEMO mirror. Set each threshold through the `mirror` block of the `.jira-workflow.local.json` in a scratch configured directory, as the smoke script does for its own.
  - Run `superseded_scan` for DEMO at `superseded_threshold` 0.4, 0.6, and 0.7. Run `similar_issues` with `key` for 5 recently created DEMO issues at `similar_threshold` 0.4, 0.5, and 0.7.
  - Read the summaries of the pairs and hits. At each threshold, count the results that read as real overlap and the ones that do not.
  - Pick the defaults. Write a ruling in the ledger with the counts. When a pick differs from decision 8, change `jw-config.sh`, `jw-config-test.sh`, and `settings.example.md`, regenerate `fixtures.ts`, and run `review-fetch-contract-test.sh`. Expected: PASS.
- [ ] **Step 7: Commit** `feat(jira-workflow): add the superseded_scan tool`. When step 6 changed a default, commit that change apart as `fix(jira-workflow): tune the mirror thresholds on live data`.

---

### Task 10: Skills

**Files:**
- Create: `plugins/jira-workflow/scripts/tests/mirror-wiring-test.sh`
- Modify: `plugins/jira-workflow/skills/jira-create/SKILL.md`, `skills/jira-align/SKILL.md`, `skills/jira-groom/SKILL.md`, `skills/jira-hierarchy-review/SKILL.md`, `references/hierarchy-review.md`, and any existing skill test that pins text that this task changes

**Interfaces:**
- Consumes: the four tool names. Tools are `mcp__jira-workflow__similar_issues`, `__parent_candidates`, `__chain_context`, and `__superseded_scan`.

The skill text decides these behaviors:

- `jira-create`, at the start of Step 4: call `similar_issues` with the drafted summary and the first 600 characters of the description.
  - When the tool prints issues at or above the threshold, show at most three. Ask one question: use one of them, link the new issue to one, or create anyway. The check never stops the create.
  - A done hit shows its status. Say when it closed, as `KEY closed N days ago covers this`.
  - "Use one" ends the skill with that key. "Link" creates the issue, then links it with `createIssueLink` and a type from `getIssueLinkTypes`.
  - Below the threshold, print the first `Mirror …` line of the tool and go on.
  - A missing or failing tool prints `Similar-issue check skipped: <reason>` and goes on.
- `jira-align`, Step 5, Orphans: call `parent_candidates` for the orphan in place of the three manual steps. Call `chain_context` with `include_self: true` for the top three candidates, and judge against the lines it prints. Quote them exactly. When a tool is missing or returns an error, follow the manual steps, which stay in the file as the fallback.
- `jira-groom`, Step 3, the `Orphans (no parent)` line: for the first five orphans, add the top three candidates of `parent_candidates` on indented lines. Each line has the key, the summary, and the similarity. A missing or failing tool prints one skip line. The groom never stops for it.
- `jira-hierarchy-review`, Step 6: after the summary, call `superseded_scan` for the project and print its pairs under `Possible overlaps (hints only)`. The hints never enter `plan.json` or `plan.md`. A missing or failing tool prints `Overlap hints skipped: <reason>`. `references/hierarchy-review.md` gets a short "Overlap hints" section that says the same.

- [ ] **Step 1: Write the failing test** `mirror-wiring-test.sh` in the style of `issue-types-wiring-test.sh`. For each skill it pins the tool name in `allowed-tools`. It also pins `never stops the create`, the three choices, and the skip lines. It pins the fallback sentence in `jira-align` and the sentence that keeps hints out of `plan.json`.
- [ ] **Step 2: Run** `bash plugins/jira-workflow/scripts/tests/mirror-wiring-test.sh`. Expected: FAIL.
- [ ] **Step 3: Edit** the four skills and the reference. Add the tool names to each `allowed-tools`. Keep each edit to the step named above.
- [ ] **Step 4: Run** the new test and every `scripts/tests/*skill*-test.sh` and `*wiring-test.sh` file. Fix a test that pinned text this task changed, and say so in the ledger. Expected: PASS. Run the STE linter on each changed `.md` file.
- [ ] **Step 5: Commit** `feat(jira-workflow): read the mirror from jira-create, jira-align, jira-groom, and the review`.

---

### Task 11: Docs and release

**Files:**
- Modify: `plugins/jira-workflow/README.md`, `CLAUDE.md` (repo root), `plugins/jira-workflow/.claude-plugin/plugin.json`, `.claude-plugin/marketplace.json`

- [ ] **Step 1: Update the docs.** In the README section "The mod", list the four tools, the mirror directory, `refresh`, and the `mirror` settings. In the repo `CLAUDE.md`, extend the paragraph "The plugin is also a mod". Say these things:
  - the mirror is a local index of every project in `jira_projects`;
  - it is derived data, and Jira stays the record;
  - a ranking is text similarity, and the model judges;
  - a sync is all or nothing;
  - the mirror lives in the user's Claude config directory, outside every repo, and every repo and worktree of one person shares it;
  - to rebuild, delete `<config dir>/jira-workflow/mirror/<cloudId>/<PROJECT>/`.

  Run the STE linter on both files and `format-md-tables` on any table you touch.
- [ ] **Step 2: Commit** `docs(jira-workflow): describe the mirror and its tools`.
- [ ] **Step 3: Run the gate and the smoke script.** Run `bash ci/gate.sh`, then `bash dev/jira-workflow/smoke-mod.sh DEMO`. Expected: both pass. The jq 1.6 pass prints `NOT RUN` on a machine with no jq 1.6, and CI covers it.
- [ ] **Step 4: Bump the version** to 0.23.0 in `plugin.json` and `marketplace.json`, and commit `chore(jira-workflow): bump to 0.23.0` as the last commit of the branch.
