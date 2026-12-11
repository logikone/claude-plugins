# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this repo is

A personal Claude Code plugin marketplace. The root of the repo acts as a marketplace that Claude Code can point at to
discover and install plugins. Each plugin lives in `plugins/<plugin-name>/`.

## Repo structure

```
.claude-plugin/marketplace.json  # Marketplace registry — what Claude Code reads when this repo is installed as a marketplace
plugins/
  <plugin-name>/
    .claude-plugin/plugin.json   # Plugin manifest (name, version, description, author)
    agents/                      # Agent definitions (.md files)
    hooks/
      hooks.json                 # Hook declarations referencing scripts via $CLAUDE_PLUGIN_ROOT
      scripts/                   # Shell scripts executed by hooks
    scripts/                     # Shell helpers invoked by skills (not hooks)
      tests/                     # Unit tests, run by ci/validate-plugins.sh
    skills/                      # Slash commands (<skill-name>/SKILL.md)
    references/                  # Reference documents loaded by skills/agents
    *.example.json               # Shared config template (to be copied to project root)
    *.local.example.json         # Per-developer config template
    settings.example.md          # Configuration documentation
    README.md
ci/                              # gate.sh, bump.sh, validate-plugins.sh, check-version-bumps.sh, lint-skills.sh; test/ holds the CI self-tests; hook-tests/ runs the hooks
dev/
  <plugin-name>/                 # Test plans, eval data, and smoke scripts. Not shipped with the plugin
docs/
  adr/                           # Architecture decision records
  superpowers/                   # Specs and plans, in specs/ and plans/
CONTEXT.md                       # Vocabulary of the repo: gate skill, engine skill, handoff, depth election
Makefile                         # Manual evals that cost real LLM calls. CI does not run them
```

## Adding a new plugin

1. Create `plugins/<plugin-name>/` with `.claude-plugin/plugin.json`
2. Add components: `agents/`, `hooks/hooks.json`, `skills/`, `references/`, example config files
3. Add an entry to `.claude-plugin/marketplace.json` with `"source": "./plugins/<plugin-name>"`
4. Keep the `version` in `marketplace.json` in sync whenever `plugin.json` is bumped

## Bump the version on every plugin change, not only new plugins

Claude Code caches an installed plugin by version. A change to an existing
plugin's scripts, skills, or hooks with no version bump leaves the cached
copy stale — `/reload-plugins` reports success but serves the old files,
since nothing told it a new version exists. Bump `plugin.json` and the
matching `marketplace.json` entry together, every time, even for a small
fix.

Run `ci/bump.sh <plugin> <patch|minor|major|X.Y.Z>` to do it. The script edits
only the version line of both files. It refuses when the two files already
disagree, or when an explicit version is not greater than the current one. Add
`--dry-run` to preview. Do not use release-please: it bumps only when its
release PR merges, and the cache problem above needs the bump inside each PR.

## Track follow-ups as GitHub issues

This repo files tickets in GitHub, not in Jira. Open follow-ups, flaky tests, and deferred work as issues in
`logikone/claude-plugins` with `gh issue create`. File as few issues as possible, and group related items in one
issue. Do not look for a Jira project or epic for this repo. A fix that closes an issue names it in the commit or PR
body. The Jira rules in the global instructions apply to the consuming projects of the jira-workflow plugin, not here.

## Run the gate before a commit

`ci/gate.sh` runs the validator (`validate`), then the same validator under jq 1.6 when a changed
file ends in `.sh` or `.jq` (`compat`), then every `ci/test/*-test.sh` as the CI workflow does
(`selftests`), then `claude plugin validate` and `claude plugin test` for each plugin that
declares hook modules (`mods`), then the version check (`versions`). The `mods` stage prints
"NOT RUN" when the `claude` CLI is missing. It prints the time of each test file and of each stage. Set `JQ_COMPAT_DIR`
to a directory that holds a jq 1.6 binary named `jq`, or the second pass reports "NOT RUN".
While you work, run only the test file that your change touches, and run the gate once
before the commit.

## What CI runs

The `ci.yml` workflow has two jobs. The first job runs `ci/validate-plugins.sh`, which discovers
`*/scripts/tests/*-test.sh` for every plugin and runs `ci/hook-tests/run.sh`. It then runs
`ci/check-version-bumps.sh`, the `ci/test/*-test.sh` self-tests, `plugins/docs-audit/tests/run-all.sh`,
and `plugins/deep/tests/validate.sh`. The second job installs Claude Code 2.1.326 and Codex 0.169.0.
It runs `claude plugin test`, the `bun test` of `server/protocol.bun.ts` and
`dev/jira-workflow/schedules.bun.ts`, and the smoke scripts `smoke-hosts.py` and `guard-host-smoke.py`.
A test that passes locally and fails only on a pull request may depend on `GITHUB_EVENT_NAME`:
some scripts act on it.

## Plugin manifest schema

`plugin.json` fields (based on existing plugins and official marketplace schema):

```json
{
  "name": "plugin-name",
  "version": "0.1.0",
  "description": "...",
  "author": {
    "name": "...",
    "email": "..."
  },
  "keywords": [
    "..."
  ]
}
```

## jira-workflow plugin

It provides Jira lifecycle management via agents, hooks, and references.

**Skills** (19): `jira-align`, `jira-comment`, `jira-create`, `jira-cron`, `jira-done`, `jira-find`, `jira-groom`,
`jira-hierarchy-review`, `jira-pr`, `jira-quality`, `jira-sprint-review`,
`jira-routine`, `jira-setup`, `jira-sprint`, `jira-sprint-plan`, `jira-standup`, `jira-start`,
`jira-transition`, and `jira-work`. `CONTEXT.md` defines the terms
gate skill, engine skill, and handoff. Run `bash ci/lint-skills.sh` after a skill change.

**Configuration** (placed in the *consuming* project's root, not this repo):

- `.jira-workflow.json` — shared, committed: sets `jira_projects` and `default_project` (the legacy single
  `jira_project` key still reads as a one-entry list), `agile_stance`, `points_scale`, `require_epic_link`,
  `issue_types`, `projects`, `sprint_auto_add`, `branch_excludes`, `hierarchy`, `type_guide_dir`
- `.jira-workflow.local.json` — per-developer, gitignored: `user_prefix` sets branch naming prefix; can also
  override `agile_stance`, `points_scale`, `sprint_auto_add`, and `type_guide_dir` (honored by skills, not by
  hooks — see below); a `hierarchy` block there is ignored. Set `watch_script` and `merge_script` here for the merge chain.

**Hook behavior**: hooks fire on `SessionStart` (initial context injection), `PostToolUse:Bash` (commit trailer
validation, branch detection), and `UserPromptSubmit` (ambient context monitor and session size monitor). Hooks use `$CLAUDE_PLUGIN_ROOT` to locate their scripts. `SessionStart` matches `startup|clear|compact` in
`hooks/hooks.json`. The Codex copy, `hooks/codex.json`, also matches `resume` and uses `$PLUGIN_ROOT`. `session-size-monitor.sh` reads `transcript_path` from the payload.
It asks the model to offer a checkpoint once for each step of `JW_SESSION_NUDGE_MB` (default 8, `0` turns it off). Hooks only honor `user_prefix` and `branch_excludes` from the local config — project-wide
settings (`agile_stance`, `points_scale`, `sprint_auto_add`, `jira_projects`) are always read from the shared file
at the top level — hooks do not resolve the `projects` block
so team-wide quality gates stay consistent. Skills perform a full merge and honor all local overrides.

**Two config readers, on purpose**: `hooks/scripts/load-config.sh` implements the hook semantics above (shared file
wins for project-wide settings); `scripts/jw-config.sh` implements the skill semantics (full merge, local wins).
Skills call `jw-config.sh` and `scripts/jw-cache.sh` rather than reading `.jira-workflow*.json` directly — see
`plugins/jira-workflow/references/helper-scripts.md`. Any skill calling them needs `Bash` in its `allowed-tools`. The plugin has more helpers than this file
names (`jw-analysis`, `jw-context`, `jw-gh-evidence`, `jw-parent-walk`, `jw-resolve`, `jw-sections`, and
`codex-routine.ts`). `references/helper-scripts.md` holds the contract of each one.

**Per-project and per-issue-type settings**: `projects.<KEY>` overrides `agile_stance`, `points_scale`,
`require_epic_link`, and `sprint_auto_add` for one project, and carries its own `issue_types` map.
`issue_types.<type>.points_scale` overrides the scale for one issue type across every project.

Resolution runs most specific first: `projects[P].issue_types[T]`, then `projects[P]`, then `issue_types[T]`,
then the flat key, then the built-in default. Project beats type — `projects.API.points_scale: "none"` wins
over `issue_types.Story: "fibonacci"` for `API/Story`, because a project that does not estimate says so about
every type it holds. Specificity beats file: a per-project value in the shared file wins over a flat value in
the local file.

Skills resolve with `jw-config.sh points-scale <issue type> <project>` and `get <key> <project>`, never a bare
`get points_scale`. The project argument is trailing here and leading in `jw-cache.sh`; the two tools have
different contracts.

Two rules follow from that key. Cached field ids and the scale are both keyed by issue type, and only the issue
supplies its type, so a skill fetches the built-ins first and requests custom fields in a second call — see
"Fetching Custom Fields" in `references/conventions.md`. And one sprint can hold two scales, which never sum —
see "Totals Across Mixed Scales" in `references/point-scale.md`.

**The cache is a role registry, not a field-definition table**: `fields[project][type][role]` records which Jira
field plays which part — `points`, `sprint`, `epic_link`. Jira custom field definitions are site-global, so an
id alone does not say what a project uses it for. A project-scoped role sits under the type key `*` and lookups
fall through to it. `{"field_id": null}` records a role the project has no field for; it is a hit, and it is
what stops a `fields: ["*all"]` discovery fetch from repeating forever. `points-field` and `sprint-field` remain
as aliases, and the pre-registry `story_points_field` / `sprint_field` sections are still read, so an existing
cache needs no migration. The cache also holds `issue` records (`issue get|put|set-status|set-parent|set-child-status`),
`cloud-id`, and `issue-types`, and `path` prints the file location. Invalidation is explicit through `forget`, never a TTL — a field id does not drift,
but a rename makes a write reject it.

`sprints[project]` holds every known sprint as Jira returns it. `sprints active` selects on `state` and uses
`endDate` only as a freshness bound: `endDate` is the planned end, and a sprint stays open until a person closes
it, so past that the lookup reports a miss and the caller re-queries. Every active-sprint query is bounded
(`ORDER BY created DESC`, `maxResults: 1`) because the sprint field carries an issue's whole sprint history —
see "Resolving the active sprint" in `references/helper-scripts.md`.

**The cache write lock is an mkdir lock** (`${CACHE}.lock`, with a pid file), because `flock` does not exist
on macOS. A waiter reclaims a lock whose pid is dead. It takes over a live holder's lock only when the lock is
older than `JW_LOCK_STALE_SECONDS` (default 10), measured from the mtime of the lock. It never counts its own
wait: a queue of waiters would otherwise delete the lock of a live holder and lose a key.

**The DoR check is a script, not an agent**: `scripts/jw-dor.sh` evaluates the five auto-evaluable Definition of
Ready criteria in jq and prints the report `jira-start`, `jira-quality`, and `jira-work` read. The rules are
mechanical, so no model call is needed. A strict label match decides acceptance criteria, and a gap on a
non-empty description carries `second_opinion: true` so the calling skill can accept the text on review and re-run
with `--accept`. The script never writes the cache and never records an absence. `jira-groom` keeps its own
inline rubric, which cites the script's contract in `references/helper-scripts.md`.

**Hierarchy alignment is a script plus a skill**: `scripts/jw-align.sh` (`prepare`, `check`, and `merge`) turns a fetched
pile of issues and their ancestors into verdicts, flags, and a stable order. It is a pure function of the Jira
data, the `hierarchy` settings from `jw-config.sh hierarchy`, and `--today`, so every teammate gets the same
bytes. It makes no Jira call and never writes the cache. The `jira-align` skill fetches the data, following
`references/alignment-fetch.md`, runs the script, and adds judgment: `conflict`, `weak fit`, and `can't tell`.
Judgment is advisory and stays unstored (`docs/adr/0004-alignment-judgment-is-advisory-and-unstored.md`). An
accepted suggestion becomes a Jira parent link, or a `fit-ok-<parent key>` label for a dismissed `weak fit`.
`jira-sprint-plan`, `jira-groom`, and `jira-start` show alignment, and none of them blocks or filters on it.
`hierarchy.*` settings come from the shared file only, so a local file cannot split a team's results. Hooks do
not read them.

On an Epic or higher issue, `jira-start` follows `references/container-triage.md` and saves the child issues.
`scripts/jw-rank.sh` ranks the Epics and their leaves before and after the top candidates get a DoR check.
The user can start a leaf or confirm a transition for the container.

`jira-start --through merge` saves each completed step with `scripts/jw-chain.sh`.
It waits for the user to approve the spec before the build and the PR before the merge.
After the merge, it runs cleanup and `jira-done`.

Before closing a parent, `jira-done` runs `scripts/jw-epic-audit.sh` on its live children.
It checks each child's acceptance criteria against the merged PR and drafts one follow-up issue per parent for deferred work.

**The hierarchy review is a script, a mod tool, and a skill**: `scripts/jw-review.sh` has seven commands. `queries`,
`pages`, and `paginate` plan and bound the fetch, and `paginate` stops a fetch that does not end with exit 3.
`prepare`, `check`, `digest`, and `plan` are pure functions of the saved Jira data, the `hierarchy` settings, and
`--today`. `check` takes the server count of each query with `--expect` and exits 2 on a difference, so a dropped
page never becomes a smaller report. The `review_fetch` tool of the mod fetches and saves the pages.
The `jira-hierarchy-review` skill reads the digest and writes proposals that `plan` checks against a closed action
vocabulary. This release writes nothing to Jira. The marker label is `catch-all`, and `review-ok-<code>` dismisses
one finding. `jira-groom` offers the review. A cloud routine cannot run the mod, so
`jira-routine` does not schedule it.

**Codex offload.** By default, backlog grooming and hierarchy review send Jira text to a ready Codex plugin.
A developer can opt out for all projects or selected projects in `.jira-workflow.local.json`.
The main thread prints the route and runs the companion through Bash. It validates stdout and runs the original local step on failure.
Hierarchy review sends only its checked digest. See `plugins/jira-workflow/references/analysis-routing.md`.

**The plugin is also a mod**: `hooks/hooks.json` lists `hooks/register.ts`, and the modules live in `hooks/lib/`.
The mod has seven tools and one guard. It acts only in a repo whose root (from `jw-config.sh root`) holds `.jira-workflow.json`.
`issue_brief` summarizes one Jira issue. `review_fetch` fetches the review data. `issue_types` lists
the issue types of a project from the cache (`jw-cache.sh issue-types get|put`, `forget issue-types`), and from
Jira on a miss. The guard on `createJiraIssue` denies an issue type that the project lacks. It fails open: a
fault in the guard lets the call pass, so the hook has no `.catch`. The mod needs Claude Code 2.1.287 or later
in a terminal, and an `ANTHROPIC_API_KEY` disables the connectors it calls. CI tests against
Claude Code 2.1.326.

**Codex is a second host**: the same skills run in Codex through `server/` (`bridge.ts`, `guard.ts`,
`runtime.ts`, `schedules.ts`, `protocol.bun.ts`), `hooks/codex.json`, and `codex-mcp.json`.
`references/hosts.md` tells a skill how to find `JW_ROOT` on either host, and
`references/codex-data-bridge.md` describes how the seven tools and the create guard work in Codex.
A change to a tool or to the guard needs a check on both hosts: run `claude plugin test`, the `bun test`
files, and the smoke scripts in `dev/jira-workflow/`.

**Two Atlassian connectors, one set of skills**: the V2 connector (`claude.ai Atlassian MCP`) replaced the V1
connector (`claude.ai Atlassian`), which stops working on 2027-03-01. A call of the mod tries the V2 server and falls
through to the V1 server, and it keeps no state (`hooks/lib/jira.ts`). The guard matches both create tools and reads
`issueType` as well as `issueTypeName`. A skill names an operation by its bare name, never by a prefixed tool name,
and `references/atlassian-connector.md` maps the operations that differ. Two differences bite quietly. The V2 type
listing has no `hierarchyLevel`, so the `issue_types` tool probes one issue of each type. And the V2 connector files a
custom field under `fields.customFields`, by label, and omits a field that has no value: `jw-dor.sh` lifts the fields
and takes `--omitted-is-unset`. `claude plugin test` cannot catch an
engine error, so run `bash dev/jira-workflow/smoke-mod.sh PROJECT` before each release. The reasons are in
`docs/adr/0005-the-mod-is-the-only-fetch-path.md`.

**The mirror ranks and never decides**: `similar_issues`, `parent_candidates`, `chain_context`, and
`superseded_scan` read a mirror of every project in `jira_projects`. The mirror is a person's copy of the issues.
Jira stays the record. It lives in the Claude config directory, at `jira-workflow/mirror/<cloudId>/<PROJECT>/` under
`$CLAUDE_CONFIG_DIR` or `~/.claude`. It sits outside every repo. A worktree with its own committed config keeps its
own root, so an in-repo mirror would rebuild once for each worktree. The config directory can itself be a git repo, so
`writeMirror` puts a `.gitignore` of `*` in the mirror root, and the mirror ignores itself. `similar_issues`, `parent_candidates`, and
`superseded_scan` rank by BM25 in TypeScript, and `chain_context` ranks nothing. A ranking is text similarity. The model judges, as ADR 0004 requires, and every answer shows
the sync time of each mirror it read. A query keeps its 24 rarest terms, so `jira-create` passes the drafted summary
alone. `parent_candidates` queries with the whole text of an issue, so it keeps 100 (`QUERY_TERMS` in `parents.ts`). A sync is all or nothing. It writes a new generation before `meta.json` and keeps the previous generation, so
a reader in another session never loses its shards. A project that cannot sync shows as unavailable in the header,
and the answer says what it leaves out. The `mirror` keys come from `jw-config.sh mirror`, where local wins:
`max_age_hours`, `similar_threshold`, `superseded_after_days`, and `superseded_threshold`. To rebuild a mirror, delete
its directory.

**`agile_stance` values**: `textbook` (blocks on DoR/DoD gaps), `pragmatic` (warns only, default), `structural` (
format-only enforcement).

## docs-audit plugin

A convergence audit of a plugin marketplace repo's docs. Five detection sub-agents
run per iteration, auto-fixes land only in human-facing files, and the run ends
with one GitHub issue.

**Configuration** (in the *consuming* repo's root): `.docs-audit.json` — shared,
committed; `.docs-audit.local.json` — gitignored. Local wins, arrays replace.
Unlike deep and jira-workflow, invalid JSON or a non-object config is fatal rather
than a fall-back-to-defaults — the audit commits and opens issues, so it should
not run under a config nobody wrote.

**Helper scripts**: `scripts/load-config.sh` (merged settings),
`scripts/match-denylist.sh` (the operational read-only gate — note the inverted
exit convention, 0 means *denied*), `scripts/iterate.sh` (run state, auto-fix
application, convergence), plus the `gh` wrappers `ensure-label.sh` and
`create-issue-fallback.sh`. All three of the first group source
`scripts/repo-root.sh` and `cd` to the repo root, so config, `.docs-audit/state/`,
and the repo-relative paths in `findings.jsonl` share one anchor. See
`plugins/docs-audit/references/helper-scripts.md`.

**`match-denylist.sh` reads config directly** rather than through
`load-config.sh`, on purpose: it union-merges `extra_operational_paths` across the
shared and local files where `load-config.sh` replaces. For a denylist, a local
override must be able to add protection and never strip it.

**`references/audit-prompt.md` is a template**, not a document to run as-is. It
carries `__DOCS_AUDIT_SCRIPTS__` / `__DOCS_AUDIT_REFS__` placeholders that SKILL.md
Step 5 substitutes with absolute paths before dispatch. Ralph-loop's Stop hook
re-feeds the body outside the skill's context, where neither `CLAUDE_PLUGIN_ROOT`
nor a marketplace-relative path resolves.

**Tests** live in `plugins/docs-audit/tests/` and run via `tests/run-all.sh` —
wired into `.github/workflows/ci.yml` directly, not through
`ci/validate-plugins.sh`'s `*/scripts/tests/*-test.sh` discovery glob.

## deep plugin

Structured profession research and topic deep dives. Skills write profession
profiles and research reports under `<output_dir>` (default `research/`).

**Configuration** (in the *consuming* project's root): `deep.json` — shared,
committed; `deep.local.json` — per-developer, gitignored. Full merge, local
wins. Unlike jira-workflow, this plugin has no hooks, so one config reader
covers it.

**Helper scripts**: `scripts/deep-config.sh` resolves settings (including the
flag > config > default precedence for `--depth` and `--live`);
`scripts/deep-artifact.sh` owns slug derivation, artifact paths, and every
profile write — plus `component-path`, which resolves where a *generated
component* lands (marketplace plugin, project `.claude/`, user `~/.claude/`, or
a named directory). Never hand-write a component path in a skill.
`scripts/deep-workflow.sh` owns run state for `deep:deep-workflow`: one manifest
per run at `<output_dir>/.deep-workflow/<slug>.json`. `put-block` replaces one
section of a profile and preserves the rest, which is what keeps `deep:persona`
from clobbering `deep:blueprint`'s output. Skills call these rather than reading
`deep.json` or hand-merging JSON — see
`plugins/deep/references/helper-scripts.md`. All three require `jq`.

**`deep-workflow` invokes, it does not inline**: it is the only skill in this
plugin carrying `Skill` in `allowed-tools`, and it deliberately breaks
`deep-profession`'s inline-by-reference precedent. `Skill` returns no value, so
the artifact path arrives on an `ARTIFACT:` line printed by the sub-skill under
`--in-workflow`, `deep-generate` reports what it wrote on a `COMPONENT:` line,
and the workflow re-reads its manifest after every sub-skill rather than relying
on recall. See
`docs/adr/0003-deep-workflow-invokes-sub-skills.md`.

## sentinel plugin

Turns a session into a named watcher for other Claude Code sessions on the
same machine. It announces its purpose and hand-off scope to each real new
session and skips ephemeral ones.

**Registry** (machine-wide, not per-project): `~/.claude/sentinels/registry.json`,
managed only through `scripts/registry.sh` — `register`, `deregister`, `touch`
(heartbeat), `update` (patches one field, reports whether peers need a
re-announcement), `list`, `get`, and `get-by-name` (for resuming a sentinel
under the same name after its session ends). A `SessionStart` hook reads this
file directly so any new session sees active sentinels even if the push
announcement missed it.

**Session discovery uses `claude agents --json`, not `ListAgents` text**:
`scripts/list-sessions.sh` wraps it for a stable `sessionId` and a `cwd` per
session. `cwd` is the real ephemeral-session signal — claude-mem's internal
observer-session housekeeping always runs under
`~/.claude-mem/observer-sessions/<n>`, whatever name it currently shows —
so `scripts/skip-session.sh` checks `cwd` first and falls back to a name
regex only when `cwd` is unavailable. Filtering by `sessionId` also survives
a mid-session rename that would break a name-based lookup.

**The socket watcher filters before an event exists, not after**:
`scripts/watch-real-sessions.sh` wraps the raw socket poll
(`scripts/watch-sockets.sh`) and resolves each new socket's pid to a session
before it reaches `Monitor`, so an ephemeral session never costs the calling
model a turn to discover it should be ignored. `scripts/sentinel-cycle.sh`
does the equivalent one-shot cycle (list, diff, classify, persist, heartbeat)
for the initial announce-to-everyone-existing pass and for periodic
reconciliation. `scripts/compose-intro.sh` and `scripts/reannounce-targets.sh`
round out the announce and re-announce paths — see
`plugins/sentinel/skills/sentinel-start/SKILL.md` for the full cycle.

## codex-watch plugin

The `codex-jobs` monitor starts with each interactive session. It checks the
enabled Codex companion every 15 seconds and reports job events in that session.
`monitors/monitors.json` starts `scripts/watch-codex.sh`. The shell tests use
a local companion fixture.
