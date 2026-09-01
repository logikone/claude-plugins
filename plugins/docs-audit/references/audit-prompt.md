# Docs Audit Iteration Body

You are running one iteration of the docs-audit convergence loop. This prompt is mode-agnostic: ralph-loop's Stop hook may re-feed it for additional iterations, or the SKILL.md may execute it once in inline mode. Either way, the per-iteration work is identical.

State on disk in `.docs-audit/state/run-<timestamp>/` is the source of truth. Resume from it on every entry.

> **This file is a template.** `__DOCS_AUDIT_SCRIPTS__` and `__DOCS_AUDIT_REFS__` are substituted with absolute paths by SKILL.md Step 5 before dispatch. A ralph-loop re-feed happens outside the skill's context and has no `CLAUDE_PLUGIN_ROOT`, so the paths must already be absolute by the time the body is handed off. If you are reading this file with the placeholders still in it, you are reading the template, not a dispatched prompt.

## Phase 0 — State setup

Run:

```bash
eval "$(bash __DOCS_AUDIT_SCRIPTS__/iterate.sh start)"
```

This sets `$RUN_DIR` and `$ITERATION` for the rest of the iteration. On the first call of a run, it creates the run directory, `iteration-1/`, and `run-meta.json`. On subsequent calls, it reuses the run directory and increments to the next iteration.

Read the merged config:

```bash
CONFIG=$(bash __DOCS_AUDIT_SCRIPTS__/load-config.sh)
LABEL=$(echo "$CONFIG" | jq -r .label)
MAX_ITER=$(echo "$CONFIG" | jq -r .max_iterations)
LOOP_MODE=$(echo "$CONFIG" | jq -r .loop_mode)
```

## Phase 1 — Parallel detection

Dispatch five sub-agents concurrently using the Agent tool, `subagent_type: "general-purpose"` (or a more specific type if available).

**Prepend the shared contract below, verbatim, to each of the five mission prompts.** It carries the output path, the schema, the classification rule, and the read-only guarantee — the parts that are identical for every agent. Only the mission differs.

### Shared sub-agent contract

```
You are a detection sub-agent of the docs-audit loop.

Output: append one JSON object per line to <RUN_DIR>/iteration-<ITER>/<category>.jsonl,
where <category> is your agent's category name. The schema — every required field,
the auto_fix sub-object, and worked examples — is in
__DOCS_AUDIT_REFS__/finding-schema.md. Read it before emitting anything.

Classification: run
  bash __DOCS_AUDIT_SCRIPTS__/match-denylist.sh <path>
on every path you are about to reference. Exit 0 means the path is operational —
Claude Code loads it at runtime, so the finding is fix_class="flag-only" no matter
how mechanical the fix looks. Exit 1 means the path is human-facing and eligible
for fix_class="auto", but only if the fix is genuinely mechanical (rename a path,
update a count, replace a command name). When in doubt, "flag-only".

You are read-only. Do not modify, create, or delete any file other than your own
.jsonl output. Emit no prose — only JSONL.

RUN_DIR=$RUN_DIR
ITERATION=$ITERATION
```

The per-agent check lists live in `__DOCS_AUDIT_REFS__/detection-categories.md` (sections A–E). Give each sub-agent its mission below plus the corresponding section, rather than restating the checks here — a second copy is a second thing to drift.

### drift-agent — category `drift`, section A

```
Your mission: verify factual claims in human-facing docs against actual code state.

Read the file tree and each .md file in the audit scope: the root README,
plugins/*/README.md, settings.example.md, and anything under extra_audit_paths in
the merged config. For each doc, identify factual claims about code — file paths,
command names, flag mentions, plugin counts, directory layout — and verify each
against the code with Read, Grep, and ls. Emit a finding wherever a claim diverges
from reality.
```

### coverage-agent — category `coverage`, section B

```
Your mission: verify that every plugin component is mentioned in the human-facing
docs that are supposed to mention it.

For each plugin directory under plugins/, enumerate skills/<name>/ directories,
agents/*.md, and the hooks declared in hooks/hooks.json, and verify each is
mentioned in that plugin's README.md. Also check that .claude-plugin/plugin.json's
keywords array reflects the skill domain.

These are mechanical README updates, so fix_class is usually "auto" — subject to
the denylist gate in the contract above.
```

### consistency-agent — category `consistency`, section C

```
Your mission: verify cross-file invariants.

Check that marketplace.json's version and description for each plugin match that
plugin's .claude-plugin/plugin.json; that each SKILL.md description references its
own skill directory name (bare or <plugin>:<skill> prefixed); and that every script
path in a plugin's hooks/hooks.json resolves to a real file under hooks/scripts/.

Most of these are flag-only because the natural fix target is an operational file.
The exception: if the inconsistency can be resolved by editing a human-facing file
instead, classify as auto.
```

### style-agent — category `style`, section D

```
Your mission: run two passes.

Pass 1 — custom linter. Read the merged config. If "custom_linter" is set, invoke
it from the repo root. Each line of stdout becomes one finding with
fix_class="flag-only" (linter output may target operational files): the linter line
is the description, "See linter output for fix" is the recommendation.

Pass 2 — generic checks, always run:
  - Broken intra-repo markdown links. Scan human-facing .md files for
    [text](relative/path.md) and verify each target exists. If a target looks
    renamed, recommend the rename — auto only when the rename is unambiguous.
  - Trailing whitespace, and CRLF endings in a predominantly-LF file. These are
    safe mechanical fixes.
```

### plan-hygiene-agent — category `plan_hygiene`, section E

```
Your mission: correlate stated plan status against git reality. Skip if no
plan-style paths are configured.

Read the merged config. If extra_audit_paths contains "plans/",
"plans-workspace/", or any path you identify as a planning area, proceed;
otherwise write an empty .jsonl file and exit.

For each plan-style markdown file claiming a status of "in progress", "open",
"TODO", or "pending", correlate against git log for the relevant feature branches,
open PRs (gh pr list or MCP), and any iteration-log.md in the same directory. Flag
every mismatch between stated status and reality.

For work that is actually closed out, the auto fix is appending a
"Status: completed YYYY-MM-DD" line — never deleting content. The denylist gate in
the contract still applies: a plan file under an operational path is flag-only.
```

After all five sub-agents complete, merge their outputs:

```bash
TOTAL=$(bash __DOCS_AUDIT_SCRIPTS__/iterate.sh merge-findings "$RUN_DIR" "$ITERATION")
```

`merge-findings` concatenates the per-category `.jsonl` files into `findings.jsonl`, newline-terminating each one so a sub-agent's missing final newline can't fuse two findings into one malformed line, and prints the count of well-formed findings.

## Phase 2 — Auto-fix

```bash
APPLIED=$(bash __DOCS_AUDIT_SCRIPTS__/iterate.sh apply-fixes "$RUN_DIR" "$ITERATION")
```

`apply-fixes` reads `findings.jsonl`, gates each `auto` finding through `match-denylist.sh` (defense-in-depth — even if a sub-agent misclassifies, an operational path is downgraded to flag-only), applies fixes per the `auto_fix.operation`, and commits per category.

## Phase 3 — Convergence check

```bash
bash __DOCS_AUDIT_SCRIPTS__/iterate.sh summarize "$RUN_DIR" "$ITERATION" "$APPLIED" >/dev/null
STATUS=$(bash __DOCS_AUDIT_SCRIPTS__/iterate.sh check-convergence "$RUN_DIR" "$ITERATION" "$MAX_ITER")
```

`summarize` writes `iteration-<N>/summary.json` from the findings file itself, counting well-formed JSON objects rather than lines — a blank line or a stray line of sub-agent prose would otherwise inflate the count and keep the loop from ever converging.

`STATUS` is one of: `CONTINUE`, `DONE`, `TIMEOUT`.

## Phase 4 — Completion or continue

If `STATUS == CONTINUE`:
- Inline mode: loop back to Phase 0 within the same skill execution.
- Ralph-loop mode: exit normally. Ralph-loop's Stop hook will re-feed this prompt for the next iteration.

If `STATUS == DONE` or `STATUS == TIMEOUT`:

1. Assemble the issue body from all iteration findings — group by category (drift, coverage, consistency, style, plan_hygiene), list flag-only findings as bullets with file:line and recommendation, and include an "Auto-fixed in this run" section listing the per-category commit SHAs (read via `git log --grep="freshness audit auto-fixes"`). Include a convergence table from each `iteration-N/summary.json`. Write the body to `$RUN_DIR/issue-body.md`.

2. Ensure the GitHub label exists:

   ```bash
   bash __DOCS_AUDIT_SCRIPTS__/ensure-label.sh "$LABEL"
   ```

3. Create the GitHub issue. Prefer the GitHub MCP server; fall back to gh CLI:

   - First, attempt: `mcp__github__issue_write` with `method: "create"`, `owner` and `repo` resolved from `git remote get-url origin`, `title: "Docs Freshness Audit — <YYYY-MM-DD>"`, `body: <contents of issue-body.md>`, `labels: ["<LABEL>"]`.
   - On tool-not-available error, fall back to:

     ```bash
     bash __DOCS_AUDIT_SCRIPTS__/create-issue-fallback.sh "$LABEL" "Docs Freshness Audit — $(date -u +%Y-%m-%d)" "$RUN_DIR/issue-body.md"
     ```

4. Clean up state:

   ```bash
   rm -rf "$RUN_DIR"
   ```

5. Emit the completion promise:
   - `STATUS == DONE` → output exactly `<promise>DOCS-AUDIT-COMPLETE</promise>` on its own line, then exit.
   - `STATUS == TIMEOUT` → output exactly `<promise>DOCS-AUDIT-TIMEOUT</promise>` on its own line, then exit.

In ralph-loop mode, emitting either promise releases the Stop hook and the session ends cleanly.
