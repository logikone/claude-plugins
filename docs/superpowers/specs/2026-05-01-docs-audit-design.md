# Docs Audit Plugin Design

**Date:** 2026-05-01
**Status:** Draft

## Overview

A new plugin, `docs-audit`, that runs a ralph-loop-style convergence audit over a Claude Code plugin marketplace repo. Detects doc drift, coverage gaps, and cross-file inconsistency; auto-fixes human-facing supporting docs; flags issues in operationally-loaded files (SKILL.md, agents, hooks, references, manifests, CLAUDE.md) for human review. Emits a single GitHub issue per run, tagged with a dedicated label.

The plugin is generic to any Claude Code plugin marketplace repo and ships through this marketplace. ralph-loop is a soft dependency: when present, the audit hands off iteration control to ralph-loop's session-level Stop hook for robustness; when absent, the audit self-loops inline.

## Plugin Structure

```
plugins/docs-audit/
  .claude-plugin/
    plugin.json
  skills/
    docs-audit/
      SKILL.md                    # Entry point — checks env, dispatches
  references/
    audit-prompt.md               # Ralph-loop-compatible prompt body
    operational-paths.md          # Read-only path patterns (single source of truth)
    finding-schema.md             # JSON shape of structured findings
    detection-categories.md       # What each sub-agent scans
  README.md
  docs-audit.example.json         # Shared config template
  docs-audit.local.example.json   # Per-developer config template
  settings.example.md             # Configuration documentation
```

## Marketplace Integration

`.claude-plugin/marketplace.json` adds:

```json
{
  "name": "docs-audit",
  "source": "./plugins/docs-audit",
  "description": "Ralph-loop convergence audit of Claude Code plugin marketplace docs — flags drift, coverage gaps, and consistency issues; auto-fixes human-facing supporting docs.",
  "version": "0.1.0"
}
```

The marketplace schema currently does not include a `recommends` field, so the soft dependency on `ralph-loop` is documented in the plugin README and detected at runtime. If marketplace schema later supports it, add `"recommends": ["ralph-loop"]`.

## Configuration

Configuration follows the `jira-workflow` pattern: shared committed config and per-developer local overrides, both placed in the *consuming* repo's root.

`.docs-audit.json` (committed):

```json
{
  "label": "doc-audit",
  "loop_mode": "auto",
  "max_iterations": 10,
  "extra_audit_paths": [],
  "extra_operational_paths": [],
  "custom_linter": null
}
```

`.docs-audit.local.json` (gitignored): same schema; any field overrides the shared file.

Field semantics:

| Field | Purpose |
|---|---|
| `label` | GitHub issue label name (created on first run if missing) |
| `loop_mode` | `"auto"` (detect ralph-loop), `"ralph-loop"` (require), `"inline"` (skip detection) |
| `max_iterations` | Hard cap on convergence iterations |
| `extra_audit_paths` | Repo-specific human-facing doc paths to include in auto-fix scope |
| `extra_operational_paths` | Repo-specific paths to add to the read-only denylist |
| `custom_linter` | Optional path to a script (relative to repo root) invoked during the style pass |

For *this* repo, `.docs-audit.json` adds:

```json
{
  "extra_audit_paths": ["plans/", "plans-workspace/", "ci/"],
  "custom_linter": "ci/lint-skills.sh"
}
```

## File Classification

### Operational paths (read-only — flag only)

These files are loaded by Claude Code at runtime; modifying them changes routing or behavior. The audit MUST NOT write to any path matching these patterns, regardless of sub-agent classification:

- `**/SKILL.md`
- `**/agents/**/*.md`
- `**/hooks/**`
- `**/references/**`
- `**/.claude-plugin/**`
- `.claude-plugin/**`
- `**/CLAUDE.md`

Plus any patterns in `extra_operational_paths` from config.

### Auto-fix paths (human-facing)

Everything outside the operational denylist that is markdown, plus a small allowlist for clarity:

- Root `README.md`
- `plugins/*/README.md`
- `plugins/*/settings.example.md`
- Any path under `extra_audit_paths` from config

A path appearing in both lists is treated as operational (read-only wins).

### Defense in depth

Three layers prevent operational writes:

1. Sub-agents classify each finding as `auto-fix` or `flag-only`.
2. The auto-fix phase runs every candidate path through the operational denylist before writing; any match is downgraded to `flag-only`.
3. Auto-fixes are committed in their own commit per category, so any regression is `git revert`-able.

## Loop Architecture

The audit is structured as a ralph-loop-compatible prompt body. Each iteration is fully resumable from on-disk state, so the same prompt re-fed by ralph-loop's Stop hook can pick up from where the previous iteration left off.

### Iteration body

```
Phase 1 — Parallel detection (5 sub-agents fired concurrently):
  drift-agent       → claims-vs-reality across human-facing docs
  coverage-agent    → components vs docs (skills enumerated, README mentions, plugin.json keywords)
  consistency-agent → cross-file invariants (versions, descriptions, names)
  style-agent       → wraps custom_linter if configured + generic checks (broken links, README section ordering)
  plan-hygiene-agent → plans/ and plans-workspace/ vs git/PR state (only runs if extra_audit_paths includes them)

Each sub-agent writes findings to its own file: .docs-audit/state/iteration-N/<category>.jsonl. After all sub-agents complete, the iteration body merges them into iteration-N/findings.jsonl. (Per-agent files prevent write races; the merge is a simple concatenation.)

Phase 2 — Auto-fix:
  For each finding with fix_class="auto" whose target path is NOT in the
  operational denylist, apply the fix. Group fixes by category and commit
  per category: "chore(docs): freshness audit auto-fixes — <category>".

Phase 3 — Convergence check:
  Read findings count and auto-fix count for current iteration.
  If both zero: increment converged-streak counter.
  If either nonzero: reset converged-streak to 0.
  If converged-streak >= 2: emit completion promise <promise>DOCS-AUDIT-COMPLETE</promise>.
  If iteration count >= max_iterations: emit <promise>DOCS-AUDIT-TIMEOUT</promise>.
```

### State files

```
.docs-audit/
  state/
    run-<YYYY-MM-DDTHHMMSS>/
      iteration-1/
        findings.jsonl
        summary.json          # {findings_count, auto_fixed_count, errors}
      iteration-2/
        ...
      run-meta.json           # {start_time, max_iterations, loop_mode, repo_sha}
```

The run directory is created on first iteration. Each subsequent iteration reads `run-meta.json` to resume; if missing, treats itself as iteration 1. After successful completion, the entire `.docs-audit/state/run-*/` directory is deleted (the GitHub issue is the durable artifact).

`.docs-audit/` is added to the consuming repo's root `.gitignore` by the skill on first run.

### Finding schema

```json
{
  "category": "drift|coverage|consistency|style|plan_hygiene",
  "severity": "high|medium|low",
  "files": ["path/to/file.md"],
  "description": "Plain-English description of the issue.",
  "recommendation": "Specific suggested action, including alternatives if ambiguous.",
  "fix_class": "auto|flag-only",
  "auto_fix": {
    "operation": "edit|append|create",
    "path": "path/to/file.md",
    "diff": "...unified diff or replacement content..."
  }
}
```

`auto_fix` is omitted for `flag-only` findings.

## Detection Categories

### A. Drift

Sub-agent: `drift-agent`

Reads each human-facing doc and verifies factual claims against the actual code state. Examples:

- Plugin README mentions `--dry-run` flag, but `jira-create/SKILL.md` no longer documents it
- Root README says "5 plugins" but only 2 exist
- CLAUDE.md describes a directory layout that no longer matches reality (operational file → flag-only)

LLM-judgment-heavy. The sub-agent receives the doc and a structural index of the codebase, then identifies claims and verifies each.

### B. Coverage

Sub-agent: `coverage-agent`

Enumerates installed components per plugin and verifies each appears in expected docs:

- Each `skills/<name>/` directory mentioned in plugin README
- Each agent in `agents/` mentioned in plugin README
- Each hook in `hooks/hooks.json` mentioned in plugin README
- `plugin.json` `keywords` array reflects skill domain (e.g., a `jira-*` skill should imply `"jira"` keyword)

Mostly mechanical with the coverage map defined in code.

### C. Cross-file consistency

Sub-agent: `consistency-agent`

Verifies invariants that span multiple files:

- `marketplace.json[].version` == `plugins/<name>/.claude-plugin/plugin.json.version` for matching name
- `marketplace.json[].description` == `plugin.json.description` for matching name
- Skill directory name == SKILL.md `description` field's referenced command (e.g., `skills/jira-find/` → description references `jira-find`)
- Hook script paths in `hooks.json` resolve to actual files under `hooks/scripts/`

All mechanical.

### D. Style

Sub-agent: `style-agent`

Two-part:

1. If `custom_linter` is configured, invoke it and parse output as findings. Each linter line maps to one finding (`flag-only`, since linter output may target operational files).
2. Generic checks always run:
   - Broken intra-repo markdown links (auto-fixable if target exists at a renamed path)
   - README section ordering (compare against template in `references/`)
   - Trailing whitespace, mixed line endings (auto-fixable)

### E. Plan hygiene

Sub-agent: `plan-hygiene-agent`

Only runs if `plans/` or `plans-workspace/` is in `extra_audit_paths`. Reads plan files and compares stated status against git/PR reality:

- Plan claims "in progress" but the corresponding feature branch is merged → flag
- Plan claims "TODO" but `plans-workspace/<name>/iteration-log.md` exists → flag
- Iteration log has stale "next iteration" entries when convergence is documented elsewhere → flag

Recommendations only; auto-fix paths in `plans/` are eligible for closing-out updates (e.g., adding a "Status: completed YYYY-MM-DD" line) but never deletion.

## Ralph-Loop Integration

### Detection

At skill start (in `SKILL.md`):

1. Read `loop_mode` from config (default `"auto"`).
2. If `"ralph-loop"`: require ralph-loop installed; error out if missing.
3. If `"inline"`: skip detection, run inline mode.
4. If `"auto"`: check for ralph-loop:
   - Plugin cache: `~/.claude/plugins/cache/claude-plugins-official/ralph-loop/`
   - Or any installed marketplace plugin matching name `ralph-loop`
   - If found → ralph-loop mode; else → inline mode.

### Ralph-loop mode

The skill emits a single instruction to invoke `/ralph-loop` with:

- The audit prompt body (loaded from `references/audit-prompt.md`)
- `--completion-promise "DOCS-AUDIT-COMPLETE"`
- `--max-iterations <max_iterations from config>`

The prompt body is iteration-resumable: on each invocation, it reads `.docs-audit/state/run-<timestamp>/run-meta.json` and `iteration-N/summary.json` to determine current iteration number and converged-streak.

### Inline mode

The skill runs the iteration loop in its own control flow, calling the same logical phases as ralph-loop mode but without Stop-hook re-entry:

```
read audit-prompt.md (used as instructions for what each iteration must do)
for iter in 1..max_iterations:
    create state directory iteration-N/
    dispatch sub-agents in parallel (each writes <category>.jsonl)
    merge per-category files into findings.jsonl
    apply auto-fixes (filtered by operational denylist)
    write summary.json
    if converged-streak >= 2: break
emit issue, clean state
```

The shared `references/audit-prompt.md` describes the per-iteration work in mode-agnostic terms; ralph-loop mode invokes it as the re-fed prompt body, inline mode reads it as a control-flow specification. No Stop hook — convergence is determined by the skill's own bookkeeping. Cancellation requires session interrupt.

### Behavioral parity

Both modes produce:

- Identical finding sets (same sub-agents, same logic)
- Identical auto-fix commits (same paths, same content)
- Identical GitHub issue body

The only difference is robustness: ralph-loop mode survives accidental session-exit attempts.

## GitHub Issue Output

### GitHub access — MCP-first with `gh` fallback

All GitHub interactions (label management, issue creation) prefer the GitHub MCP server when available, falling back to the `gh` CLI otherwise. Detection at runtime: attempt the MCP call first; on tool-not-available error, fall back to the equivalent `gh` command.

| Operation | MCP path | `gh` fallback |
|---|---|---|
| Check label exists | `mcp__github__get_label` | `gh label list --json name -q '.[].name' \| grep -qx "<label>"` |
| Create label | (no MCP equivalent at time of writing) | `gh label create "<label>" --description "..." --color "BFD4F2"` |
| Create issue | `mcp__github__issue_write` (method `create`) | `gh issue create --label "<label>" --title "..." --body-file ...` |

Because label creation has no MCP equivalent currently, label setup always uses `gh` regardless of MCP availability. If a future MCP version adds label management, the spec should be updated to prefer it.

### Label setup

On every run, before opening the issue:

1. Check existence: prefer `mcp__github__get_label` (returns 404 if missing); fall back to `gh label list --json name -q '.[].name' | grep -qx "<label>"`.
2. If absent, create with `gh label create "<label>" --description "Output of docs-audit ralph-loop" --color "BFD4F2"`.

Idempotent.

### Issue body

```markdown
# Docs Freshness Audit — <YYYY-MM-DD HH:MM TZ>

**Repo SHA at run:** <short-sha>
**Loop mode:** ralph-loop | inline
**Converged in:** N iterations (M auto-fix iterations + K zero-add)

## Auto-fixed in this run

- [<short-sha>] chore(docs): freshness audit auto-fixes — coverage
- [<short-sha>] chore(docs): freshness audit auto-fixes — style

(If no auto-fixes, this section says "No auto-fixes applied.")

## Findings requiring human review

### Drift (N findings)

- **plugins/jira-workflow/README.md:42** — describes a `--dry-run` flag but `jira-create/SKILL.md` no longer mentions it.
  - **Recommendation:** restore the flag in the skill, or remove from README.

### Coverage gaps (N findings)

- ...

### Cross-file consistency (N findings)

- (clean)

### Style (N findings)

- ...

### Plan hygiene (N findings)

- ...

## Convergence

<details>
<summary>Iteration history</summary>

| Iter | Findings | Auto-fixed | Streak |
|---|---|---|---|
| 1 | 12 | 8 | 0 |
| 2 | 4 | 4 | 0 |
| 3 | 0 | 0 | 1 |
| 4 | 0 | 0 | 2 (converged) |

</details>
```

### Issue creation

Preferred (GitHub MCP):

```
mcp__github__issue_write(
  method: "create",
  owner: <repo-owner>,
  repo: <repo-name>,
  title: "Docs Freshness Audit — <YYYY-MM-DD>",
  body: <contents of issue-body.md>,
  labels: ["<label>"]
)
```

Repo owner/name resolved from `git remote get-url origin` parsing.

Fallback (`gh` CLI):

```bash
gh issue create \
  --label "<label>" \
  --title "Docs Freshness Audit — $(date -u +%Y-%m-%d)" \
  --body-file .docs-audit/state/run-<timestamp>/issue-body.md
```

One fresh issue per run. Old issues remain open until manually closed.

## Skill Entry Point

`skills/docs-audit/SKILL.md` is intentionally short — it dispatches to the audit prompt body in `references/audit-prompt.md`. Approximate flow:

1. Verify the consuming repo is a plugin marketplace (`.claude-plugin/marketplace.json` exists). Error if not.
2. Read `.docs-audit.json` and `.docs-audit.local.json` (latter overrides former).
3. Add `.docs-audit/` to the repo's root `.gitignore` if absent.
4. Detect loop mode per config and ralph-loop availability.
5. Hand off:
   - Ralph-loop mode: emit `/ralph-loop` invocation with the audit prompt as the loop body.
   - Inline mode: load `references/audit-prompt.md` and execute the iteration loop directly.

## Out of Scope (v1)

- **Cadence wrapper** — the skill is invoked manually or via the user's own `/schedule` routine. No scheduling infrastructure shipped in the plugin.
- **Cross-run comparison** — each run is independent; the skill does not diff against prior issues to suppress already-known findings. (Could be a v2 improvement: pass the most recent open issue's findings as input to suppress duplicates.)
- **PR-based remediation** — auto-fixes commit directly to the working branch. Opening a separate fix PR is out of scope.
- **Multi-plugin parallelism** — sub-agents are parallel within an iteration but iterate the whole repo at once, not per-plugin. For very large marketplaces this could change, but not for the current shape (1–10 plugins).

## Acceptance Criteria

- [ ] `plugins/docs-audit/` exists with the file structure above and is registered in `.claude-plugin/marketplace.json`.
- [ ] Running the skill in this repo produces a GitHub issue with the dedicated label, populated with findings across all five categories.
- [ ] Auto-fixes never modify any path matching the operational denylist (verified by a test that injects a deliberate "drift" issue in a SKILL.md file and confirms it is reported as `flag-only`).
- [ ] With ralph-loop installed and `loop_mode: "auto"`, the skill hands off to `/ralph-loop`. With ralph-loop uninstalled, the skill runs inline. With `loop_mode: "ralph-loop"` and ralph-loop missing, the skill errors clearly.
- [ ] State files under `.docs-audit/` are gitignored and cleaned up after a successful run.
- [ ] Idempotent label creation: running on a fresh repo creates the label; subsequent runs do not error.
- [ ] Convergence: a clean repo (no findings) terminates within ≤3 iterations.
- [ ] GitHub access: when the GitHub MCP server is available, issue creation goes through `mcp__github__issue_write`. When unavailable, falls back transparently to `gh issue create`. Label setup always uses `gh` (no MCP equivalent at present).
