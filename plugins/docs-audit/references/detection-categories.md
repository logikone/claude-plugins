# Detection Categories

Five sub-agents run in parallel per iteration. Each writes findings to `<category>.jsonl` in the iteration directory.

## A. Drift (`drift-agent`)

Reads each human-facing doc and verifies factual claims against actual code state.

**Inputs:** repo file tree, plugin manifests, skill/agent/hook listings.

**Examples of findings:**
- Plugin README mentions a flag/option that the SKILL.md no longer documents
- Root README claims "5 plugins" but only 2 exist
- CLAUDE.md or AGENTS.md describes a directory layout that no longer matches reality (operational → flag-only)

LLM-judgment-heavy; the sub-agent receives docs and a structural index, identifies claims, and verifies each.

## B. Coverage (`coverage-agent`)

Enumerates components per plugin and verifies each appears in expected docs.

**Checks:**
- Each `skills/<name>/` directory mentioned in the plugin's `README.md`
- Each agent in `agents/` mentioned in plugin README
- Each hook in `hooks/hooks.json` mentioned in plugin README
- `plugin.json` `keywords` array reflects skill domain

Mostly mechanical with the coverage map enumerated by reading the filesystem.

## C. Cross-file consistency (`consistency-agent`)

Verifies invariants spanning multiple files.

**Checks:**
- `marketplace.json[].version` == `plugins/<name>/.claude-plugin/plugin.json.version`
- `marketplace.json[].description` == `plugin.json.description`
- Skill directory name matches the SKILL.md description's referenced command
- Hook script paths in `hooks.json` resolve to actual files under `hooks/scripts/`

All mechanical.

## D. Style (`style-agent`)

Two-part:

1. If `custom_linter` is configured (path relative to repo root), invoke it. Each linter line maps to one finding (`flag-only`).
2. Generic checks (always run):
   - Broken intra-repo markdown links — auto-fixable if a renamed target is found
   - README section ordering against template
   - Trailing whitespace and mixed line endings — auto-fixable

## E. Plan hygiene (`plan-hygiene-agent`)

Only runs if any path under `plans/` or `plans-workspace/` (or any path from `extra_audit_paths`) is configured. Reads plan files and compares stated status against git/PR reality.

**Checks:**
- Plan claims "in progress" but the corresponding feature branch is merged → flag
- Plan claims "TODO" but `plans-workspace/<name>/iteration-log.md` exists → flag
- Iteration log has stale "next iteration" entries when convergence is documented

Recommendations only; auto-fix paths in `plans/` are eligible for closing-out updates (e.g., adding a "Status: completed YYYY-MM-DD" line) but never deletion.
