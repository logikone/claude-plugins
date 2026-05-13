# Jira Context On All Branches Design

**Date:** 2026-05-12
**Status:** Draft
**Plugin:** `jira-workflow`

## Overview

Make `jira-workflow` capable of analyzing Jira context on every branch, including the default branch (`main`/`master`), and let the determination use conversation content — not just git branch and commit signals. The hook becomes a thin trigger; the `jira-context-analyzer` agent does the determination. The main agent supplies a brief conversation summary so the analyzer has signal beyond what git alone exposes.

This addresses two real-world workflows currently dropped on the floor:

1. **Start on main, switch mid-session to a feature branch.** Today, `session-start.sh` exits early on excluded branches, never writes a state file, and `context-monitor.sh` then has nothing to compare against — the branch switch is never noticed.
2. **Stay on main while doing meaningful work.** Today, the analyzer hard-fails to `confidence: none` on excluded branches even when conversation content makes the work scope obvious.

`branch_excludes` remains the right knob for the validation hooks (`commit-validator.sh`, `branch-detector.sh`) — direct commits to main shouldn't get pestered about missing `Jira-Issue:` trailers. The change is to **decouple context discovery from `branch_excludes`** while leaving validation untouched.

## Architecture

Three layers, three small changes:

1. **Hooks (thin trigger).** `session-start.sh` and `context-monitor.sh` stop consulting `branch_excludes`. They run on every branch. State-change debouncing in `context-monitor.sh` is unchanged, so the "ambient" nudges stay quiet when nothing has changed.
2. **Agent (does the thinking).** `jira-context-analyzer` accepts a new documented input, `conversation_summary`. Its `should_suggest` logic no longer hard-fails on main/master — `confidence` is driven by signal strength, not branch identity. JQL keywords are drawn from the union of git signals, free-text, and conversation summary.
3. **Main agent (passes context).** The injected SessionStart and context-monitor texts, plus the `/jira-find` skill body, instruct the main model: when no key is resolved and work is in progress, distill a 1–3 sentence summary of what's being discussed and pass it along (as `/jira-find` argument and/or as `conversation_summary` to the analyzer).

The main → feature flow works because state-change debouncing fires on branch switch. The stay-on-main flow relies on `/jira-find` (user-invoked); per agreement, we do not aim to nag automatically on main.

## State File: Per-Session

The current state file path `<gitdir>/jira-ctx` is shared across all sessions in the same working tree. Two concurrent sessions in the same checkout will stomp each other and miss state changes. (Git worktrees are already isolated — `git rev-parse --git-dir` returns the linked worktree's gitdir.)

**New scheme**: per-session state files under a dedicated directory.

- Path: `<gitdir>/jira-workflow/state-<session_id>` (or `${TMPDIR:-/tmp}/jira-workflow/state-<session_id>` if not in a git repo).
- Both `session-start.sh` and `context-monitor.sh` read the `session_id` from the JSON payload on stdin:

  ```bash
  payload=$(cat)
  session_id=$(printf '%s' "$payload" | jq -r '.session_id // empty')
  ```

  If `session_id` is missing or empty, fall back to a stable per-process token (e.g. `pid-$$`) so the hook still runs but doesn't share state.
- `session-start.sh` opportunistically removes state files older than 30 days from the same directory at the start of each session. Cheap, bounded, no cron.
- The state file's content format is unchanged (`branch|issue_in_branch|commit_keys`).
- Single-session behavior is identical to today.

## Hook Changes

### `session-start.sh`

- Remove the `jw_branch_excluded "$branch" && exit 0` early-exit.
- Read `session_id` from stdin payload, derive new state-file path, ensure the parent directory exists.
- Always write the initial state file (even when there's no Jira key — recording `main||` is fine).
- Always emit the SessionStart context block. The block's text is mostly unchanged; the wording is updated only to reference `/jira-find` with a conversation summary (see "Injected-Context Texts" below).
- Run the 30-day cleanup pass on the state directory.

### `context-monitor.sh`

- Remove the `jw_branch_excluded` early-exit.
- Remove the `[ -f "$state_file" ] || exit 0` guard. Replace the `prev_state=$(cat "$state_file")` line with `prev_state=$(cat "$state_file" 2>/dev/null || true)` so a missing file (first run, no session-start ever ran) results in `prev_state=""` and the current state is emitted as a change.
- Read `session_id` from stdin payload, derive the same per-session state-file path as session-start.
- Everything downstream of state comparison is unchanged.

### Untouched

- `commit-validator.sh` — still consults `branch_excludes`. Direct commits to main don't require `Jira-Issue:` trailer.
- `branch-detector.sh` — still consults `branch_excludes`. Release/hotfix branches aren't expected to carry a key in their name.

## Agent Contract: `jira-context-analyzer`

### New input

```
conversation_summary: optional. Main-agent-generated 1-3 sentence summary
  of what's currently being worked on in this session. Should mention
  domain/feature, key filenames or paths, error messages or symptoms, and
  any verbs that hint at the action (refactor, add, fix, migrate, etc.).
  Omit if no meaningful work signal exists yet.
```

`free_text` (user-provided plain-text argument to `/jira-find`) is unchanged. Both inputs are optional and may coexist; both are treated as **additional search-term sources** alongside git signals.

### `should_suggest` logic

Replace the current branch-name-driven gate with a signal-strength gate. Search-term sources are: `file-path-keywords`, `free_text`, `conversation_summary`. (Branch name is a key-extraction source only, not a search-term source — same as today.)

- `confidence: high` — a direct project key was extracted from branch or commit trailers. `primary_key` is set.
- `confidence: medium` — no direct key, but at least one substantive search-term source is present. "Substantive" means: a non-empty list of file paths, OR a free-text/summary string of meaningful length (rule of thumb: ≥3 words or contains a recognizable noun phrase). Multiple sources strengthen but don't change the confidence bucket.
- `confidence: low` — a search-term source is present but degenerate (single short token, no noun phrase). Reserved for edge cases; not expected to be common.
- `confidence: none` — no search-term sources at all.

`should_suggest` becomes:
- `true` when `confidence ≥ medium` AND no `primary_key` was extracted (search makes sense).
- `false` when `primary_key` is set (just return the key) or `confidence` is `low`/`none`.

The hard "branch is main/master → confidence: none" rule is removed. The agent's edge-cases section is updated accordingly.

### Output

Structurally unchanged from today's JSON shape. Same fields: `signals`, `extracted_keys`, `confidence`, `primary_key`, `jql_query`, `search_terms`, `should_suggest`, `reason`. The `signals` block gets a `conversation_summary` field reflecting what the main agent passed in (or `null`).

### Tools

`tools: ["Bash"]` is unchanged. The main agent does file inspection and summarization. (Tracked as a watch-item in [#12](https://github.com/logikone/claude-plugins/issues/12) — revisit if main-agent summaries prove inadequate.)

## Injected-Context Texts

### `session-start.sh` SessionStart block

Append one sentence to the existing text:

> When you offer `/jira-find` here, include a brief description of what's been discussed in this session so the search uses conversation content, not just git state.

### `context-monitor.sh` UserPromptSubmit block

Replace the existing "apply the same judgment as the session-start prompt" sentence with a more concrete hint:

> If no key is detected and meaningful work appears in progress, `/jira-find` can take a short summary of recent conversation to suggest matching issues — pass that summary as the free-text argument.

### `skills/jira-find/SKILL.md`

Add a step before JQL construction:

> **Conversation summary**: if the session has discussed work that isn't yet reflected in git (file paths mentioned but not modified, errors discussed, a feature being designed), distill into a 1–3 sentence summary and include its noun phrases in the JQL keyword set alongside path keywords and free-text.

### `references/conventions.md`

Add a paragraph documenting the signal hierarchy: branch key (authoritative) → commit trailers (authoritative) → file paths + conversation summary (search-builder inputs). Note that the conversation summary is what the main model contributes when git signals alone are insufficient.

## Testing

The plugin has established test infrastructure (Layer 1 structural lint, `ci/test/validate-test.sh` pattern, `test-load-config.sh`). New or extended tests should cover:

- `session-start.sh` writes state and emits context on main (no early-exit).
- `session-start.sh` writes state to per-session path and runs the 30-day cleanup pass.
- `context-monitor.sh` fires when branch changes `main` → `feat/PROJ-1`.
- `context-monitor.sh` stays silent when state hasn't changed.
- `context-monitor.sh` handles missing state file (first prompt after install with no prior session-start).
- `context-monitor.sh` isolates two concurrent sessions: independent state-change detection.
- `commit-validator.sh` still skips on excluded branches (regression guard).
- `branch-detector.sh` still skips on excluded branches (regression guard).
- `jira-context-analyzer`: `confidence: medium` lights up on main when conversation_summary provides ≥2 signals.
- `jira-context-analyzer`: `should_suggest: true` on main when confidence ≥ medium and no primary_key.

## Configuration

No new config knobs. `branch_excludes` keeps its current semantics (commit/branch validation only). `agile_stance`, `points_scale`, `sprint_auto_add`, `user_prefix`, `jira_project` are unaffected.

If a user wants to fully opt out of ambient context updates on a specific branch, the existing `$TMPDIR/jira-skip-session` sentinel (honored by `context-monitor.sh`) is the documented escape hatch.

## Deferred Work

Tracked as GitHub issues so it doesn't get lost:

- [#11](https://github.com/logikone/claude-plugins/issues/11) — Refactor `jira-find` to delegate signal gathering to `jira-context-analyzer` (current overlap is mild but real).
- [#12](https://github.com/logikone/claude-plugins/issues/12) — Watch-item on the analyzer's `tools: ["Bash"]` allowance; revisit if main-agent summaries prove inadequate.

Out of scope for this design:

- Changing the other 15 skills. Only `/jira-find` walks the "no key resolved yet → search Jira" path.
- Any new config knob. The existing controls are sufficient.

## Acceptance Criteria

1. Session started on `main` writes a per-session state file and emits the SessionStart context block.
2. User switching from `main` to a feature branch mid-session triggers a context-update emission on the next prompt.
3. Two concurrent sessions in the same working tree each maintain independent state and each emit context updates when they observe a change.
4. `jira-context-analyzer` returns `confidence ≥ medium` and `should_suggest: true` for an on-main session where the main agent supplied a meaningful `conversation_summary` and no `primary_key` was extracted.
5. Direct commit to `main` does **not** produce a "missing `Jira-Issue:` trailer" warning from `commit-validator.sh`.
6. State files older than 30 days are removed from `<gitdir>/jira-workflow/` (or the TMPDIR fallback) at session start.
7. All existing tests pass; new tests covering the above pass.
