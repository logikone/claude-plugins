# Operational Paths — Read-Only

Files matching these glob patterns are loaded by Claude Code at runtime; modifying them changes routing or behavior. The docs-audit auto-fix phase MUST NOT write to any path matching these patterns, regardless of sub-agent classification.

## Base patterns (always applied)

Seven operational categories, enumerated below as the glob patterns the matcher uses. Several categories are expressed as a pair of patterns (top-level + nested) because bash's `**` in `[[ ]]` requires at least one path segment and therefore does not match the zero-segment case on its own.

- `**/SKILL.md` (plus `SKILL.md` for top-level)
- `**/agents/*.md` and `**/agents/**/*.md` (direct children + nested)
- `**/hooks/**`
- `**/references/**`
- `**/.claude-plugin/**` (plus `.claude-plugin/**` for top-level)
- `**/CLAUDE.md` (plus `CLAUDE.md` for top-level)

## Configurable additions

The `extra_operational_paths` field in `.docs-audit.json` adds patterns to this list. A path appearing in both the base patterns and the auto-fix allowlist is treated as operational (read-only wins).

## Matcher contract

`scripts/match-denylist.sh <path>` exits 0 if the path matches any pattern (operational), exits 1 if not (auto-fix eligible). The script reads the base patterns from this file and the configured extras from `.docs-audit.json`.
