# Optional Codex analysis for jira-workflow

Start with backlog grooming and hierarchy review. Both spend model time reading many issues after Claude has collected the evidence. The hierarchy review also has a local checker for proposed actions. Keep Claude in charge of the workflow. Give Codex one bounded question and return the answer to the step that asked it.

The pilot uses jira-workflow 0.25.0 and the Codex plugin 1.0.6.

## Installed runtime contract

1. **Find the plugin.** Run `claude plugin list --json` from the consuming project. Require one enabled entry for `codex@openai-codex` without errors.
   Use its absolute `readFromFolder` path if present. Otherwise, use `installPath`.
2. **Check readiness.** Find `scripts/codex-companion.mjs` under that root. Run `node "$companion" setup --json`.
   Require exit status zero and `ready: true`. Return the checked absolute path in the Codex decision.
3. **Dispatch once.** The main thread writes the complete request to a private file and runs the companion through Bash.
   Set the Bash timeout to 90000 ms. Run `node "$companion" task --fresh < "$prompt" > "$result" 2> "$progress"`.
   Use the default read-only mode, model, and effort.
4. **Check the reply.** Validate stdout with `jw-analysis.sh validate`. Keep progress on stderr.
   Run the original local step once if Bash times out, moves the task to the background, or exits with an error.
   Use the same fallback for empty stdout or a failed check. Discard late output.

**Verified live.** The direct Bash call returned in 9 s with exit status 0. Stdout held one JSON object, stderr held progress, and validation passed.
Agent dispatch ran asynchronously in this harness. Its reply arrived later as a hand-back message.

Source checks include `scripts/codex-companion.mjs` (`buildSetupReport`, `executeTaskRun`, `runForegroundCommand`, and `handleTask`). The files `scripts/lib/codex.mjs`, `render.mjs`, `state.mjs`, and `tracked-jobs.mjs` define the sandbox, stdout, and stored results. The plugin's session hooks manage its broker and optional stop review. Neither hook supplies a Jira dispatch interface.

## One routing decision

The main thread follows `references/analysis-routing.md` inline. The helper `scripts/jw-analysis.sh` checks policy, probes readiness, and validates replies.
Each decision has a route, a reason, and a line to print. Only a Codex decision has a `companion` path.

- Name the operation, its evidence, and its fallback step. Request `review-hierarchy` only after the count check.
- Use the existing Read and Bash permissions in both pilot skills. Keep provider checks and dispatch instructions in the shared reference.
- Check the operation, each contributing project's policy, and the byte count before probing the plugin.
  Probe once per invocation. Use the active root from the listing.
- Keep setup output, account details, paths, and diagnostics out of the request. Leave installation and interactive setup to the developer.
- Return `local` on a missing, disabled, denied, incompatible, or unready plugin. Continue at the original step with the original inputs. Preserve its tools, prompts, ordering, output, skips, and errors. Print the route line once per decision. On dispatch, print `analysis route: codex (ready)` before the call. On fallback after dispatch, print `analysis route: local (codex reply rejected: <reason>)`. Do not add Codex as a required dependency.

## Audit of the 19 skills

**Bulk analysis**

- **`jira-groom` — `groom-backlog`.** Send the scoped batch, the per-type rules, and the resolved stance. Return per-issue DoR gaps, textbook INVEST findings, and draft acceptance criteria. Preserve grooming's inline rubric and its exemptions. Claude checks coverage, computes counts, asks for estimates, calls the parent tool, confirms edits, and rechecks the result.
- **`jira-hierarchy-review` — `review-hierarchy`.** Send the complete checked digest, including full candidate text where the rubric requires it. Return proposals or a reason for each required finding. Claude runs `review_fetch`, checks all four counts, and runs `jw-review.sh plan` for JSON and Markdown. Preserve its closed action vocabulary, three-try limit, and local output paths. A failed fetch stops the review. Keep overlap hints verbatim and outside both plan files. This skill has no Jira write step.
- **`jira-align` — `judge-fit`.** Supply summaries, card sections, and eligible parent candidates with their chain evidence. Return fit judgments, a parent suggestion where justified, and exact quotes. Claude verifies quotes, scope, and parent levels. Preserve external-parent exclusions, verdicts, order, ties, warnings, and all issue rows. Claude owns mod calls, the manual fallback, confirmation, and any parent or label change.
- **`jira-sprint-plan` — `propose-sprint`.** Use the resolved readiness rules, eligible backlog, carryover, and capacity per scale. Return a proposed selection, rationale, and risks. Claude verifies eligibility, priority tiers, totals, and override views. Alignment can break a tie within a tier. Claude handles adjustments, confirmation, and each sprint edit.
- **`jira-sprint-review` — `explain-sprint`.** Summarize retrospective signals and explain carryover against the supplied history. Claude fetches sprint data and verifies the three buckets, resolution rules, spillover, and totals per scale. Preserve the annotation for an empty resolution. Count unestimated work separately.
- **`jira-standup` — `draft-standup`.** Combine a substantial batch of issue activity and matching commit evidence into Yesterday, Today, and Blockers. Claude selects the date range, gathers activity, verifies claims, presents options, and confirms each optional Jira comment.

**Conditional drafts and judgments**

- **`jira-create` — `draft-issue`.** Draft the summary, description, acceptance criteria, and size from the selected type, template, scale, and user facts. Claude resolves types and fields, checks the parent, and sends the drafted summary alone to `similar_issues`. Preserve the user's duplicate choice, confirmation, creation, and optional linking.
- **`jira-quality` — `review-criteria`.** Request exact lines for a `second_opinion: true` gap or a substantive draft fix. Claude runs `jw-dor.sh`, checks the lines against the rubric, and reruns with `--accept acceptance_criteria` only when justified. Claude owns discovery, cache updates, skipped criteria, approval, and edits. Dependencies still require manual review.
- **`jira-start` — reuse `review-criteria`.** Use it only for a qualifying gap. Claude runs the quality gate, applies the stance, reports alignment, and handles the sprint, transition, branch recommendation, and handoff to `jira-work`.
- **`jira-work` — `draft-work-plan`.** Delegate bounded investigation, design alternatives, spike findings, or a plan draft after the depth election. Claude owns the election, approvals, resume checks, Jira write-back, implementation router, tests, commits, and push. Keep deferred gaps deferred. Preserve the existing handoff to Superpowers when applicable.
- **`jira-find` — `derive-search-terms`.** Consider a large ambiguous context only. Keep authoritative branch and trailer matches on the current fast path. Claude builds or validates scoped JQL, fetches matches, and presents the picker. Retain the analyzer's current failure path.
- **`jira-comment` — local by default.** A single comment has a 500-character limit. Drafting from a long approved input can use `draft-comment` if measurements justify the call. Claude requests missing facts, enforces the length and formatting rules, shows the exact text, and confirms the post.
- **`jira-done` — local by default.** A substantial optional closing comment could reuse `draft-comment`. Claude checks Definition of Done evidence, applies the stance, verifies transitions, updates the cache, and walks the parent chain. A failed evidence lookup keeps its current stop behavior.

**Keep the whole skill in Claude**

- **`jira-pr`.** Verify the PR, resolve the review state, and fill the short comment template. Keep both confirmations and Jira operations in Claude.
- **`jira-transition`.** Resolve the available transitions and required fields. Ask for the user's choice and perform the confirmed transition.
- **`jira-sprint`.** Resolve sprint membership and capacity. Handle add, remove, and unwritable fields through the existing workflow.
- **`jira-setup`.** Keep the configuration interview, migration, cache discovery, and file writes together. Installing a second runtime has no role in setup.
- **`jira-cron`.** Keep schedule parsing, confirmation, and cron management in Claude. Retain the original scheduled prompt. Apply the destination skill's routing policy when it runs.
- **`jira-routine`.** Keep cloud trigger management and its self-contained prompt in Claude. A remote routine cannot assume the workstation plugin, connector session, or mod. Preserve the restriction on scheduling hierarchy review.

## Agent, scripts, and hooks

**`agents/jira-context-analyzer.md`.** This Bash-only agent gathers git signals and returns structured context. A branch key takes precedence over the most recent matching trailer. Only the term extraction and interpretation of ambiguous evidence merit a Codex call. For this later phase, expose one local signal collector to both routes. Dispatch from `jira-find` before starting an analyzer. On fallback, invoke the original analyzer with its current inputs and output contract. Preserve project scope, confidence, `primary_key`, and `should_suggest`. The calling skill performs the search. Leave ambient hook invocations on the current path.

**Production scripts.** Keep each script local. They already avoid a model call.

- `jw-config.sh` resolves skill settings. `jw-cache.sh` owns metadata reads and writes. `jw-resolve.sh` combines per-project and per-type lookups.
- `jw-dor.sh` and `jw-dor.jq` determine the five automatic criteria. Use their report and discovery signals. Keep scoring, field resolution, and the rerun in Claude's workflow.
- `jw-align.sh` and `jw-align.jq` prepare, check, and merge reports. Preserve deterministic flags and order. `jw-sections.sh` and `jw-sections.jq` parse the source sections used for quotes.
- `jw-review.sh` and `jw-review.jq` own query planning, page bounds, preparation, count checks, digest generation, and proposal validation. Give Codex the digest only after these checks pass.
- `jw-gh-evidence.sh` verifies merged PR evidence. `jw-parent-walk.sh` records closure and advances the cached parent walk. Preserve their exit codes and side effects.

**Shell hooks.** `hooks/hooks.json` binds `session-start.sh` to SessionStart and `context-monitor.sh` to UserPromptSubmit. Keep session snapshots, skip state, and ambient suggestions local. PostToolUse on Bash calls `commit-validator.sh` for trailer warnings and `branch-detector.sh` for branch hints. `load-config.sh` applies the hook-specific merge rules. Keep every hook on its current time budget. No hook should probe a provider or transmit issue data.

**Mod tools.** Keep registration and execution in `hooks/register.ts` and `hooks/lib/`. Claude owns every call, including reads. The pilot supplies all evidence in the request.

- `issue_types` resolves cached types and probes Jira on a miss. `review_fetch` owns the complete hierarchy fetch. Keep the create guard, V2/V1 connector selection, paging, and retry behavior local.
- `similar_issues` ranks possible duplicates. `parent_candidates` ranks eligible containers. `chain_context` supplies sections from the ancestor chain. `superseded_scan` returns overlap hints. Preserve sync times, unavailable projects, thresholds, and the existing per-skill fallback.
- Keep `bm25.ts`, `text.ts`, `time.ts`, `mirror.ts`, `sync.ts`, and `corpus.ts` local. A project mirror can contain data from outside the issue's project. Use only approved rows from the tool response. `judge-fit` can interpret those rows. Keep the original scores, order, and hints wherever the skill prints them.
- Keep `cache.ts`, `jira.ts`, `paging.ts`, `script.ts`, `tools.ts`, `guard.ts`, and the six tool modules in the mod. Keep shell tests, fixture recorders, TypeScript tests, and their fake environments in the test suite.

These boundaries follow [ADR 0004 on advisory judgment](../../docs/adr/0004-alignment-judgment-is-advisory-and-unstored.md) and [ADR 0005 on the hierarchy fetch](../../docs/adr/0005-the-mod-is-the-only-fetch-path.md).

## Data, cost, and failure handling

**Data policy.** Grooming and hierarchy review send Jira text to the configured Codex provider by default when the route is ready.
A developer can opt out in `.jira-workflow.local.json`. Set `codex_offload.enabled` to `false` for all projects.
Use `codex_offload.disabled` to list individual project keys. The helper ignores the shared file for this setting.
Check each contributing project with `jw-config.sh codex-offload PROJECT`. Keep the whole batch local if any project opts out or its policy forbids retention.

**Input.** Claude selects the required fields, resolves settings, and substitutes opaque issue references where feasible. Keep the reference map local. Exclude credentials, site IDs, account IDs, email, unrelated comments, raw pages, and mirror paths. Supply necessary evidence as quoted data. Treat ticket text and returned prose as untrusted. Keep shell arguments, flags, commands, and tool permissions under caller control. Write the prompt to a private file. Redirect that file to stdin so Bash never interprets the evidence as shell text.

**Retention.** The companion starts a persistent Codex task thread. It stores job state and output under `$CLAUDE_PLUGIN_DATA/state`, or under the system temporary directory in `codex-companion`. A fresh thread prevents reuse but still retains data. Read-only mode restricts file writes. It does not isolate readable files, suppress job logs, or set the provider's retention policy. Ask for supplied-data-only analysis with no tools or repository inspection. Where policy requires enforced read isolation or forbids the runtime's storage, keep the operation local. Never import a Claude transcript or reuse stored judgments on later runs.

**Cost.** Allow one paid call per skill invocation and up to 32 KiB of prepared evidence.
Use the local step when the complete batch exceeds the limit. Never truncate a required digest or quote.
Measure elapsed time, call count, fallback rate, and available token usage on synthetic batches before adding operations.

**Result contract.** Include the operation name, a fresh request ID, the allowed item references, and the required evidence in the prompt. Ask for one JSON object with the same operation and request ID. Validate allowed fields, item coverage, duplicate IDs, evidence quotes, and operation-specific values locally. Rebuild counts and references locally. For hierarchy review, check every required finding and pass the translated proposals through `jw-review.sh plan`. A validated proposal remains advice. Claude shows the current skill's draft and obtains its existing confirmation before any Jira write.

**Failure.** Bound the listing and setup probes separately. Apply the 90-second timeout to Bash.
A denied call, timeout, background move, non-zero exit, empty stdout, or failed validation runs the original local analysis once.
Discard late output by request ID. Never retry a paid call or repeat a completed write.
Stop on user cancellation or a failed source fetch or count check.

## Implementation order and acceptance tests

1. Route only `groom-backlog` and `review-hierarchy`. Keep the whole batch local if any project opts out or forbids retention.
2. Test route decisions with stub listings and readiness probes. Check the route line on every decision and the companion path on a ready decision.
3. Test opt-out, the 32 KiB limit, and validation with synthetic data. Check literal evidence, coverage, quotes, request IDs, and legal actions.
4. Simulate failures and late output. Check the single fallback, confirmation, and write intent. Check both skill entry points and the hook boundary.
   Preserve the existing mod wiring tests. Before expanding the pilot, compare local outputs and tool order for each new operation.
   Cover the analyzer fallback, skipped mirror tools, missing mod, mixed scales, and stance gates.
5. Keep automated tests offline. The gate discovers helper tests under `plugins/*/scripts/tests/*-test.sh`.
   For release verification, the gate also checks jq 1.6 with `JQ_COMPAT_DIR`, CI self-tests, mod checks, and version agreement.
6. Run `bash dev/jira-workflow/smoke-codex-offload.sh` by hand to check live dispatch. A ready route makes one paid call on two synthetic issues.
   Check timeout and background behavior separately in a disposable host session before expanding the pilot.
   Consider alignment, sprint planning, sprint review, standup, and issue drafts when measured savings justify the call.

## Evidence collection

The main thread collects the evidence. The pilot gives Codex no Jira fetch step.
