# Container triage in jira-start: implementation plan

**Goal:** `jira-start` on an Epic or higher issue ranks child Epics and leaf issues and says what to start first.

**Spec:** `docs/superpowers/specs/2026-11-19-jira-start-container-triage-design.md`. Read it first. It decides every behavior.

**Tech:** bash, jq 1.6-compatible, the existing `jw-*` scripts, the shell test style in `plugins/jira-workflow/scripts/tests/`.

## Global constraints

- Work on branch `feat/jira-start-container-triage` in `/Users/dev/Source-Personal/claude-plugins`. Do not commit. Do not push.
- jq code must run on jq 1.6. Study `jw-align.jq` and `jw-review.jq` for the accepted idioms.
- No Jira call and no model call in any script. Scripts are pure functions of their input and `--today`.
- Write prose in Simplified Technical English. No AI attribution anywhere.
- Test files are named `*-test.sh` so `ci/gate.sh` finds them. Run only the test file that you change.
- Keep real Jira data out of the repo. Use invented keys such as `PROG-1` and `EPIC-2`.
- Do not edit `jira-work`, `jw-dor.*`, or `jw-align.*`.

## Task 1: the ranking script

**Files:** create `plugins/jira-workflow/scripts/jw-rank.sh`, `jw-rank.jq`, `scripts/tests/jw-rank-test.sh`, fixtures under `scripts/tests/fixtures/rank/`. Modify `scripts/jw-config.sh`.

**Settings.** Add `hierarchy.priority_unset` to the `hierarchy` block of `jw-config.sh`. Default `["Medium"]`. Validate it like the
sibling array settings (an array of strings). Add the default and the validation to `jw-config-test.sh`. Reuse the existing priority
order setting and `hierarchy.hard_signals.due_soon_days`. Do not add copies.

**Interface.**
`jw-rank.sh check [--today YYYY-MM-DD] [--dor FILE] [FILE]`

Input is one JSON object, from FILE or stdin, shaped like the input of `jw-align.sh check` plus a `root` key:
`root` (the container key), `issues` (every descendant as `{key, fields}`), `ancestors` (containers above the root, may be empty),
`types` (each with `hierarchyLevel`). Fields read: `status`, `issuetype`, `priority`, `parent`, `duedate`, `issuelinks`, `summary`,
`assignee`. `--dor FILE` is an optional JSON map `{KEY: "pass" | "fail:<criterion>"}`. A key that is not in the map has DoR
`unchecked`, and the script does not demote it.

Output is one JSON object: `meta` (root, today, settings used, counts), `epics` (ranked, each with `key`, `summary`, `effective_priority`,
`ready`, `blocked`, `unblocks`, `rank`), `groups` with four arrays: `start_now`, `next_wave`, `not_ready`, `in_flight`. Each leaf entry holds
`key`, `summary`, `epic`, `effective_priority`, `priority_source` (`own`, `inherited:<KEY>`, or `default`), `flags` (`due soon`, `overdue`),
`reason` (for `not_ready`), and `after` (the blocker keys, for `next_wave`). Exit 2 on malformed input. Exit 0 otherwise.

**Rules.** Follow the spec section "Ranking" exactly. Points that the spec leaves to you:
- A leaf is any issue whose type has `hierarchyLevel` 0. A level above 0 below the root is an Epic for ranking.
- `start_now` holds at most 5 leaves under each of the top 3 Epics. Put the leaves that the caps cut into `next_wave` with
  `reason` set to `cap`. Print the caps in `meta`.
- A blocker counts as open unless its status category is Done. A blocker outside the input counts as open.
- `next_wave` holds a ready leaf whose only open blockers are `start_now` leaves. Compute waves from the link graph, and stop on a cycle:
  put every leaf of a cycle into `not_ready` with `reason` `cycle`.
- A Done leaf appears nowhere. An In Progress leaf goes to `in_flight` only.
- Sort order inside a group is the spec order: priority, due date, Jira rank (array position in the input), key.

**Steps (TDD).**
1. Write `jw-rank-test.sh` and fixtures for: priority inheritance through two levels, Medium as unset, `priority_unset: []`, a default
   rank for a chain with no set priority, an open blocker, a Done blocker, a blocker outside the input, a wave of two, a cycle, Done and
   In Progress leaves, an empty container, the Start-now caps, `overdue` and `due soon` flags, `--dor` demotion, a missing `--dor` key,
   and malformed input (exit 2). Run it and watch it fail.
2. Implement `jw-rank.sh` and `jw-rank.jq` until the test passes. Run `jw-config-test.sh` too.
3. Run `bash ci/validate-plugins.sh` for the touched files if it exists as a quick check.

**Report.** Write the full report to `$CLAUDE_JOB_DIR/tmp/codex-rank-report.md`. Reply in under 15 lines: status, test results, concerns,
report path.

## Task 2: the skill, the recipe, and the release

Starts after Task 1 passes review. Depends on the `jw-rank.sh` contract above.

**Files:** modify `skills/jira-start/SKILL.md`, `plugins/jira-workflow/references/helper-scripts.md`, `settings.example.md`,
`CLAUDE.md` (repo root), the three version files. Create `references/container-triage.md`. Create or extend a wiring test in
`scripts/tests/` in the style of `jira-align-skill-test.sh`.

**Content.**
- `container-triage.md`: the fetch recipe (types, one bounded `parent in (...)` query per level, server counts, the 4-level and
  500-issue caps, stop on a count mismatch), the two-pass DoR step (run `jw-rank.sh check`, run `jw-dor.sh check` for the top
  candidates only, run `jw-rank.sh check --dor`), and the output layout from the spec. Reuse `alignment-fetch.md` by link.
- `SKILL.md`: add the trigger after Step 1, the container-mode section, the skip list, the offer to transition, and the leaf pick that
  re-enters the normal flow. Add the new reference to "Reference Files". Keep the existing steps unchanged for a leaf issue.
- `helper-scripts.md`: the `jw-rank.sh` contract and exit codes.
- `settings.example.md`: `hierarchy.priority_unset`.
- Root `CLAUDE.md`: one short paragraph under the jira-workflow section.
- Versions: bump `jira-workflow` to 0.27.0 in `.claude-plugin/plugin.json`, `.codex-plugin/plugin.json`, and the `marketplace.json` entry.

**Steps.** Write the wiring test first (it asserts that SKILL.md names the trigger, the reference, and `jw-rank.sh`, and that the
reference exists). Watch it fail. Make it pass. Run the version check from `ci/`.

**Report.** Write the full report to `$CLAUDE_JOB_DIR/tmp/codex-skill-report.md`. Reply in under 15 lines.

## Review focus

- A tree where an Epic has no leaf. The output must still list the Epic.
- A leaf that two Epics claim through links. The leaf appears once.
- A priority name that the order setting does not list. Rank it below the listed names and keep it visible.
- A container that holds another container (Program, Initiative, Epic, leaf). Epic ranking must roll up from all leaves below.

## After both tasks

Claude runs `ci/gate.sh`, reads the diff, signs one commit `feat(jira-workflow): rank child work when jira-start runs on an Epic`
(no DEMO key, per the repo's chore and feat practice), and asks before the push.
