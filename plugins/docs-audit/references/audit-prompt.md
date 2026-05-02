# Docs Audit Iteration Body

You are running one iteration of the docs-audit convergence loop. This prompt is mode-agnostic: ralph-loop's Stop hook may re-feed it for additional iterations, or the SKILL.md may execute it once in inline mode. Either way, the per-iteration work is identical.

State on disk in `.docs-audit/state/run-<timestamp>/` is the source of truth. Resume from it on every entry.

## Phase 0 — State setup

Run:

```bash
eval "$(bash plugins/docs-audit/scripts/iterate.sh start)"
```

This sets `$RUN_DIR` and `$ITERATION` for the rest of the iteration. On the first call of a run, it creates the run directory, `iteration-1/`, and `run-meta.json`. On subsequent calls, it reuses the run directory and increments to the next iteration.

Read the merged config:

```bash
CONFIG=$(bash plugins/docs-audit/scripts/load-config.sh)
LABEL=$(echo "$CONFIG" | jq -r .label)
MAX_ITER=$(echo "$CONFIG" | jq -r .max_iterations)
LOOP_MODE=$(echo "$CONFIG" | jq -r .loop_mode)
```

## Phase 1 — Parallel detection

Dispatch five sub-agents concurrently using the Agent tool. Each writes findings to `$RUN_DIR/iteration-$ITERATION/<category>.jsonl` per the schema in `references/finding-schema.md`.

For each sub-agent below, use `subagent_type: "general-purpose"` (or a more specific type if available) and provide the prompt content shown.

### drift-agent

```
You are the drift-agent of the docs-audit loop. Verify factual claims in human-facing docs against actual code state.

Inputs: read the file tree, read each .md file under the audit scope (root README, plugins/*/README.md, settings.example.md, files under extra_audit_paths from .docs-audit.json).

For each doc, identify factual claims about code (file paths, command names, flag/option mentions, plugin counts, directory layout). Verify each claim against the code (use Read, Grep, ls). When a claim diverges from reality, emit a finding.

Schema (one JSON per line, append to <RUN_DIR>/iteration-<ITER>/drift.jsonl):
{"category":"drift", "severity":"high|medium|low", "files":[<path>], "description":"<plain-English>", "recommendation":"<specific>", "fix_class":"auto|flag-only", "auto_fix":{...} }

Classification rule: fix_class="flag-only" if the file matches the operational denylist (run plugins/docs-audit/scripts/match-denylist.sh on each path before classifying). Else "auto" if the fix is mechanical (rename a path, update a count, replace a command name).

Do not modify any files yourself. Output only the JSONL.

RUN_DIR=$RUN_DIR
ITERATION=$ITERATION
```

### coverage-agent

```
You are the coverage-agent of the docs-audit loop. Verify that every plugin component is mentioned in the expected human-facing docs.

For each plugin directory under plugins/:
  - List skills/<name>/ directories. Verify each is mentioned in the plugin's README.md.
  - List agents/*.md. Verify each is mentioned in README.md.
  - Read hooks/hooks.json (if present). Verify each declared hook is mentioned in README.md.
  - Read .claude-plugin/plugin.json. Verify keywords array reflects the skill domain.

Append findings to <RUN_DIR>/iteration-<ITER>/coverage.jsonl per the schema. Default fix_class is "auto" — these are mechanical README updates. Use match-denylist.sh to verify the target path is human-facing before classifying as auto.

Do not modify files. Output only JSONL.

RUN_DIR=$RUN_DIR
ITERATION=$ITERATION
```

### consistency-agent

```
You are the consistency-agent of the docs-audit loop. Verify cross-file invariants.

Checks:
  1. .claude-plugin/marketplace.json[].version == plugins/<name>/.claude-plugin/plugin.json.version (per plugin name)
  2. .claude-plugin/marketplace.json[].description == plugin.json.description
  3. For each plugins/<name>/skills/<skill-name>/SKILL.md: the description field references <skill-name> (or the prefixed form like <plugin>:<skill-name>)
  4. For each plugins/<name>/hooks/hooks.json: every script path under "command" or "hooks[].command" resolves to a real file under plugins/<name>/hooks/scripts/

Append findings to <RUN_DIR>/iteration-<ITER>/consistency.jsonl. Most of these are flag-only because the natural fix targets operational files (.claude-plugin/, SKILL.md, hooks.json). The exception: if the inconsistency can be resolved by editing a non-operational file, classify as auto.

Do not modify files. Output only JSONL.

RUN_DIR=$RUN_DIR
ITERATION=$ITERATION
```

### style-agent

```
You are the style-agent of the docs-audit loop. Run two passes:

Pass 1 — Custom linter:
  Read .docs-audit.json (or .local.json). If "custom_linter" is set, invoke it from the repo root. Each line of stdout becomes one finding (fix_class="flag-only" — linter output may target operational files). Use the linter line as the description; "See linter output for fix" as the recommendation.

Pass 2 — Generic checks (always run):
  - Broken intra-repo markdown links: scan all human-facing .md files for [text](relative/path.md) and verify each target exists. If a target was renamed (search for a file with similar name), recommend the rename. fix_class="auto" if the rename is unambiguous, "flag-only" otherwise.
  - Trailing whitespace on lines, mixed line endings (CRLF in a file with predominantly LF). fix_class="auto" — these are safe mechanical fixes.

Append findings to <RUN_DIR>/iteration-<ITER>/style.jsonl. Use match-denylist.sh on each path before classifying.

Do not modify files. Output only JSONL.

RUN_DIR=$RUN_DIR
ITERATION=$ITERATION
```

### plan-hygiene-agent

```
You are the plan-hygiene-agent of the docs-audit loop. Skip if no plan-style paths are configured.

Read .docs-audit.json. If extra_audit_paths contains "plans/" or "plans-workspace/" (or any path you identify as a planning area), proceed; otherwise write an empty file and exit.

For each plan-style markdown file:
  - If the doc claims a status of "in progress", "open", "TODO", or "pending", correlate against git state:
    * git log for relevant feature branches
    * Open PRs (gh pr list or via MCP)
    * Iteration log files (e.g., iteration-log.md) in the same directory
  - Flag mismatches: stated status diverges from reality.
  - For closed-out work (status should be "completed"): if the file is in a non-operational path, fix_class="auto" with an "append a Status: completed YYYY-MM-DD line"; never delete content.

Append findings to <RUN_DIR>/iteration-<ITER>/plan_hygiene.jsonl.

Do not modify files. Output only JSONL.

RUN_DIR=$RUN_DIR
ITERATION=$ITERATION
```

After all five sub-agents complete, merge their outputs:

```bash
cat $RUN_DIR/iteration-$ITERATION/*.jsonl > $RUN_DIR/iteration-$ITERATION/findings.jsonl 2>/dev/null || true
```

## Phase 2 — Auto-fix

```bash
APPLIED=$(bash plugins/docs-audit/scripts/iterate.sh apply-fixes "$RUN_DIR" "$ITERATION")
```

`iterate.sh apply-fixes` reads `findings.jsonl`, gates each `auto` finding through `match-denylist.sh` (defense-in-depth — even if a sub-agent misclassifies, an operational path is downgraded to flag-only), applies fixes per the `auto_fix.operation`, and commits per category.

## Phase 3 — Convergence check

Compute the iteration summary and check convergence:

```bash
TOTAL=$(wc -l < $RUN_DIR/iteration-$ITERATION/findings.jsonl 2>/dev/null || echo 0)
cat > $RUN_DIR/iteration-$ITERATION/summary.json <<JSON
{"findings_count": $TOTAL, "auto_fixed_count": $APPLIED}
JSON

STATUS=$(bash plugins/docs-audit/scripts/iterate.sh check-convergence "$RUN_DIR" "$ITERATION" "$MAX_ITER")
```

`STATUS` is one of: `CONTINUE`, `DONE`, `TIMEOUT`.

## Phase 4 — Completion or continue

If `STATUS == CONTINUE`:
- Inline mode: loop back to Phase 0 within the same skill execution.
- Ralph-loop mode: exit normally. Ralph-loop's Stop hook will re-feed this prompt for the next iteration.

If `STATUS == DONE` or `STATUS == TIMEOUT`:

1. Assemble the issue body from all iteration findings — group by category (drift, coverage, consistency, style, plan_hygiene), list flag-only findings as bullets with file:line and recommendation, and include an "Auto-fixed in this run" section listing the per-category commit SHAs (read via `git log --grep="freshness audit auto-fixes"`). Include a convergence table from each `iteration-N/summary.json`. Write the body to `$RUN_DIR/issue-body.md`.

2. Ensure the GitHub label exists:

   ```bash
   bash plugins/docs-audit/scripts/ensure-label.sh "$LABEL"
   ```

3. Create the GitHub issue. Prefer the GitHub MCP server; fall back to gh CLI:

   - First, attempt: `mcp__github__issue_write` with `method: "create"`, `owner` and `repo` resolved from `git remote get-url origin`, `title: "Docs Freshness Audit — <YYYY-MM-DD>"`, `body: <contents of issue-body.md>`, `labels: ["<LABEL>"]`.
   - On tool-not-available error, fall back to:

     ```bash
     bash plugins/docs-audit/scripts/create-issue-fallback.sh "$LABEL" "Docs Freshness Audit — $(date -u +%Y-%m-%d)" "$RUN_DIR/issue-body.md"
     ```

4. Clean up state:

   ```bash
   rm -rf "$RUN_DIR"
   ```

5. Emit the completion promise:
   - `STATUS == DONE` → output exactly `<promise>DOCS-AUDIT-COMPLETE</promise>` on its own line, then exit.
   - `STATUS == TIMEOUT` → output exactly `<promise>DOCS-AUDIT-TIMEOUT</promise>` on its own line, then exit.

In ralph-loop mode, emitting either promise releases the Stop hook and the session ends cleanly.
