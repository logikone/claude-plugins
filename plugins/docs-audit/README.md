# docs-audit

Ralph-loop convergence audit for Claude Code plugin marketplace repositories. Detects doc drift, coverage gaps, cross-file inconsistency, style violations, and plan-hygiene issues. Auto-fixes human-facing supporting docs (READMEs, plans). Flags issues in operationally-loaded files (SKILL.md, agents, hooks, references, manifests, CLAUDE.md) for human review. Emits one fresh GitHub issue per run, tagged with a dedicated label.

## What it does

- Scans the consuming marketplace repo across five categories (drift, coverage, consistency, style, plan-hygiene)
- Auto-fixes mechanical issues in human-facing docs only — operational files are read-only
- Iterates until convergence (two consecutive zero-add iterations) or hits the configured max
- Posts a single GitHub issue summarizing findings, with auto-fix commit SHAs and per-finding recommendations

## Installation

Install via the marketplace this plugin ships in:

```
/plugin marketplace add logikone
/plugin install docs-audit@logikone
```

ralph-loop is a *recommended* dependency. With it installed, docs-audit hands iteration control to ralph-loop's session-level Stop hook for robustness against premature exits. Without it, the audit runs inline in a single skill execution.

```
/plugin install ralph-loop@claude-plugins-official
```

## Configuration

Place configuration files in your *consuming* repo's root:

- `.docs-audit.json` — shared, committed, team-wide
- `.docs-audit.local.json` — gitignored, per-developer overrides

See `settings.example.md` for the full schema. The plugin works with no config (all defaults).

For *this* marketplace repo's `.docs-audit.json`:

```json
{
  "extra_audit_paths": ["plans/", "plans-workspace/", "ci/"],
  "custom_linter": "ci/lint-skills.sh"
}
```

## Usage

Invoke from a marketplace repo:

```
/docs-audit
```

The skill detects whether ralph-loop is installed and dispatches accordingly. With ralph-loop: the audit runs as a ralph-loop body and converges across iterations. Without: the audit runs inline in a single skill execution.

When the audit completes, it opens a GitHub issue labeled `doc-audit` (configurable) summarizing the findings. The label is created automatically on first run if absent.

## GitHub access

Issue creation prefers the GitHub MCP server (`mcp__github__issue_write`) when available, falling back transparently to the `gh` CLI. Label management always uses `gh` (no MCP equivalent at present).

## Read-only paths (operational denylist)

The audit will never modify any file matching:

- `**/SKILL.md`
- `**/agents/**/*.md`
- `**/hooks/**`
- `**/references/**`
- `**/.claude-plugin/**`
- `.claude-plugin/**`
- `**/CLAUDE.md`
- `**/AGENTS.md`

These files are loaded by Claude Code at runtime; mistakes here change behavior. Issues in these files are reported as `flag-only` — the audit recommends a fix but never writes to the file.

## State

The audit creates `.docs-audit/state/run-<timestamp>/` for per-run state. The skill adds `.docs-audit/` and `.docs-audit.local.json` to your repo's `.gitignore` on first run. State is cleaned up automatically after a successful run; failed/interrupted runs leave state on disk for debugging.

## Helper scripts

Everything the skill and the audit prompt would otherwise inline lives in
`scripts/`: `load-config.sh` (merged settings), `match-denylist.sh` (the
operational read-only gate), `iterate.sh` (loop state, auto-fix application,
convergence), and the two `gh` wrappers `ensure-label.sh` and
`create-issue-fallback.sh`. All of them resolve the consuming repo's root
themselves, so an audit started from a subdirectory reads the same config and
writes the same state as one started from the root. `jq` is required; the two
GitHub scripts also need `gh`.

`references/helper-scripts.md` is the contract — read it before changing a caller.

## Tests

```
bash plugins/docs-audit/tests/run-all.sh
```

Or via the top-level Makefile:

```
make docs-audit-test
```

## Spec

See `docs/superpowers/specs/2026-05-01-docs-audit-design.md` for the full design.
