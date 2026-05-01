# Layer 1 — Structural Lint

**Goal:** Catch malformed SKILL.md files, placeholder leaks, and broken cross-references *before* CI hits any LLM-based layer. This is the cheapest layer and the one that recovers the most ground from the Apr 30, 2026 audit (memory S1042 / S1054).

## Why this layer matters

The Apr 30 audit (16 skills, manual review) surfaced a class of issues that are 100% mechanically detectable:

- 5 SKILL.md descriptions had "what tail" sentences that should have been trimmed (memory 1445/1447).
- `jira-context-analyzer` had a `MYPROJ`/`DEMO` placeholder typo (memory 974).
- `jira-quality-checker` was missing the Dependencies DoR criterion in the rubric (memory 974).
- `jira-cron` references `CronCreate` / `CronList` / `CronDelete` without flagging them as deferred tools (memory S1061).
- The README's Automatic Hooks section omitted `SessionStart` until the docs audit fixed it (memory 982).

A static linter would have caught all of these in seconds. Without one, every regression must be re-discovered manually.

## Scope

Runs against:

- `plugins/<plugin>/skills/<skill>/SKILL.md` — every skill in the marketplace
- `plugins/<plugin>/agents/*.md` — agent definitions
- `plugins/<plugin>/.claude-plugin/plugin.json` — manifest
- `.claude-plugin/marketplace.json` — registry

Does **not** run against:

- Hook scripts → covered in Layer 6
- Reference docs (`references/*.md`) → these are documentation, not contracts

## Checks

### Frontmatter shape
- Every SKILL.md and agent .md has `name` and `description` keys.
- `name` matches `[a-z0-9-]+` and the parent directory name.
- Frontmatter total length ≤ 1024 chars.
- `description` is non-empty.

### Description hygiene
- Description starts with one of: `Use when`, `This skill should be used when`, `Use this skill`. Triggers are the description's job.
- Description does **not** end with a "what tail" — a sentence that summarizes the skill's workflow rather than its trigger. Heuristic: flag descriptions whose final sentence starts with a verb other than `Use` / `Triggers` / `Activates` and contains one of: `then`, `before`, `after`, `produces`, `outputs`, `reviews`, `transitions`.

### Placeholder hygiene
- No literal `MYPROJ`, `PROJ-XXXX`, `DEMO-XXXX`, `${USER_PREFIX}`, `${POINTS_SCALE}`, or `<your-key>` strings appear outside fenced code blocks or `references/`.
- Every `${...}` interpolation in non-code prose corresponds to a key defined in `.jira-workflow.example.json` or `.jira-workflow.local.example.json`.

### Cross-reference integrity
- Every `references/X.md` mentioned in a SKILL.md exists on disk.
- Every other skill referenced in prose (e.g. `jira-quality`, `jira-start`) exists in the same plugin's `skills/` directory.
- Every agent name mentioned in a skill exists in the plugin's `agents/`.

### Tool annotations
- Skills that mention deferred-only tools (`CronCreate`, `CronList`, `CronDelete`, `EnterPlanMode`, `WebFetch`, `WebSearch`, `TaskCreate`, `AskUserQuestion`, etc.) include a load-via-ToolSearch note nearby. Maintain the deferred-tool list in `ci/deferred-tools.txt` and grep for any mention without the annotation.

### Config-key consistency
- Skills that reference `points_scale`, `agile_stance`, `user_prefix`, `branch_excludes`, `sprint_auto_add`, `jira_project`, `github_repo` use the exact key spelling defined in `.jira-workflow.example.json`. Catch typos like `branch_exclude` or `agile_stance_value`.

### Plugin manifest sanity
- `plugin.json#version` matches the version in `.claude-plugin/marketplace.json` for the corresponding source. (Memory 977 — this drifted between 0.1.0 and 0.1.1 silently.)

## Implementation

`ci/lint-skills.sh` — bash, dependencies limited to `jq`, `yq`, `grep`, `awk`. Each check produces line-anchored output (`path/SKILL.md:42: description ends with workflow-summary sentence`).

Skeleton:

```bash
#!/usr/bin/env bash
set -euo pipefail

fail=0
for skill in plugins/*/skills/*/SKILL.md; do
  check_frontmatter   "$skill" || fail=1
  check_description   "$skill" || fail=1
  check_placeholders  "$skill" || fail=1
  check_cross_refs    "$skill" || fail=1
  check_tool_annot    "$skill" || fail=1
  check_config_keys   "$skill" || fail=1
done

check_version_sync || fail=1

exit $fail
```

Wire into `ci/validate-plugins.sh` as a follow-on step so existing CI picks it up without a workflow change.

## Test corpus

Create `ci/lint-skills.test/` with intentionally broken fixtures:

- `bad-frontmatter/SKILL.md` — missing `description` key
- `what-tail-description/SKILL.md` — known-bad description ending in workflow summary
- `placeholder-leak/SKILL.md` — contains `MYPROJ` outside any code fence
- `broken-xref/SKILL.md` — references `references/missing.md`
- `unannotated-deferred/SKILL.md` — mentions `CronCreate` without note
- `version-drift/plugin.json` + `marketplace.json` — versions out of sync

Run the linter against each and assert it exits non-zero with the expected error code/line.

## Run frequency

Every PR via existing CI. Total runtime target: < 5 seconds for the full marketplace.

## Acceptance

- `ci/lint-skills.sh` passes against `main` HEAD.
- Each fixture in `ci/lint-skills.test/` produces the expected failure with the expected message.
- An intentional regression PR (e.g. add `MYPROJ` to a skill body) is blocked by CI.
