# AGENTS.md

This file provides guidance to AI coding agents, such as Claude Code and Codex, when they work with code in this repository.
A one-line `CLAUDE.md` imports this file for Claude Code.

## What this repo is

A personal Claude Code plugin marketplace. Claude Code reads the root of the repo as a marketplace and
discovers the plugins in it. Each plugin lives in `plugins/<plugin-name>/`. The marketplace also ships
`jira-workflow` for Codex. The root `README.md` has the installation steps for the marketplace and for one
plugin.

## Repo structure

```
.claude-plugin/marketplace.json  # Marketplace registry — what Claude Code reads when this repo is installed as a marketplace
.github/
  workflows/ci.yml               # The only workflow; edit it to change CI
  dependabot.yml                 # Weekly update checks for GitHub Actions
plugins/
  <plugin-name>/
    .claude-plugin/plugin.json   # Plugin manifest (name, version, description, author)
    .codex-plugin/plugin.json    # Codex manifest, jira-workflow only; same version as the Claude manifest
    agents/                      # Agent definitions (.md files)
    hooks/
      hooks.json                 # Hook declarations referencing scripts via $CLAUDE_PLUGIN_ROOT
      scripts/                   # Shell scripts executed by hooks
      register.ts, lib/          # Hook module and its handlers (jira-workflow only)
    monitors/monitors.json       # Monitor declarations (codex-watch)
    scripts/                     # Shell helpers that skills, hook modules, and monitors run
      tests/                     # Unit tests, run by ci/validate-plugins.sh
    server/                      # Codex MCP server (jira-workflow only)
    skills/                      # Slash commands (<skill-name>/SKILL.md)
    references/                  # Reference documents loaded by skills/agents
    *.example.json               # Shared config template (to be copied to project root)
    *.local.example.json         # Per-developer config template
    settings.example.md          # Configuration documentation
    README.md
ci/                              # gate.sh, bump.sh, validate-plugins.sh, check-version-bumps.sh, lint-skills.sh
  lib/common.sh                  # Output helpers that the CI scripts source
  test/                          # CI self-tests
  hook-tests/                    # Runs the hooks
  agent-tests/run-agent.sh       # Lists agent test cases, prints prompts, checks saved results
  deferred-tools.txt             # Tool names that the skill linter treats as deferred
  lint-skills.test/fixtures/     # Fixtures for the skill linter tests
dev/
  <plugin-name>/                 # Test plans, eval data, and smoke scripts. Not shipped with the plugin
docs/
  adr/                           # Architecture decision records
  superpowers/                   # Specs and plans, in specs/ and plans/
CONTEXT.md                       # Vocabulary of the repo: gate skill, engine skill, handoff, depth election
Makefile                         # Manual workflows. Run `make help` to list them
```

The `Makefile` holds evals that cost real LLM calls, an offline retrieval eval, and local plugin tests.
CI does not run the `Makefile`. CI runs the `deep` and `docs-audit` test scripts directly.

## Adding a new plugin

1. Create `plugins/<plugin-name>/` with `.claude-plugin/plugin.json`
2. Add the components that the plugin uses, such as `skills/`, `agents/`, `hooks/hooks.json`,
   `monitors/monitors.json`, `references/`, and example config files. The validator requires the manifest
   and checks the `hooks/` and `scripts/` directories only when they exist.
3. Add an entry to `.claude-plugin/marketplace.json` with `"source": "./plugins/<plugin-name>"`
4. Keep the `version` in `marketplace.json` in sync whenever `plugin.json` is bumped

## Bump the version on every plugin change, not only new plugins

Claude Code caches an installed plugin by version. A change to the scripts, skills, or hooks of an existing
plugin with no version bump leaves the cached copy stale. `/reload-plugins` reports success but serves the
old files, because nothing told it that a new version exists. Bump `plugin.json` and the matching
`marketplace.json` entry together, every time, even for a small fix.

Run `ci/bump.sh <plugin> <patch|minor|major|X.Y.Z>` to do it. The script edits only the version line of
both files. It refuses when the two files already disagree, or when an explicit version is not greater than
the current one. Add `--dry-run` to preview.

The Codex manifest `plugins/jira-workflow/.codex-plugin/plugin.json` carries the same version as the Claude
manifest. `ci/bump.sh` writes it with the other two files, and it refuses to run when the Codex version
differs. `ci/validate-plugins.sh` fails on a mismatch.

Do not use release-please. It bumps a version only when its release PR merges, and the cache problem above
needs the bump inside each PR.

## Track follow-ups as GitHub issues

This repo files tickets in GitHub, not in Jira. Open follow-ups, flaky tests, and deferred work as issues in
`logikone/claude-plugins` with `gh issue create`. File as few issues as possible, and group related items in
one issue. Do not look for a Jira project or epic for this repo. A fix that closes an issue names it in the
commit or PR body. The Jira rules in the global instructions apply to the consuming projects of the
jira-workflow plugin, not here.

## Run the gate before a commit

`ci/gate.sh` runs five stages. A failed stage does not stop the later ones.

1. `validate` runs the validator, `ci/validate-plugins.sh`.
2. `compat` runs the same validator under jq 1.6, when a changed file ends in `.sh` or `.jq` (`auto`).
3. `selftests` runs every `ci/test/*-test.sh`. The gate expands the glob, so a new file runs without a
   change to the gate.
4. `mods` runs `claude plugin validate` and `claude plugin test` for each plugin that declares hook modules.
5. `versions` runs the version check.

The `mods` stage prints "NOT RUN" when the `claude` CLI is missing. The `compat` stage prints "NOT RUN" when
it needs jq 1.6 and `JQ_COMPAT_DIR` is unset. Set `JQ_COMPAT_DIR` to a directory that holds a jq 1.6 binary
named `jq`. A requested pass with an invalid binary exits 2, and so does `--compat=always` without a
directory. The gate prints the time of each stage. The validator prints its ten slowest checks, a total, and
the wall time.

The validator runs the test files in a pool, `VALIDATE_JOBS` at a time (default: the CPU count, `1` runs them
one at a time). The logs print in a stable order after the pool ends. Each file gets its own `TMPDIR`, which
isolates a path built from `${TMPDIR:-/tmp}`. On macOS, a bare `mktemp` ignores `TMPDIR`, but each call
still makes a unique path. A new test file must not share a fixed path with another test. A
timing-sensitive file goes in `ci/serial-tests.txt`, and it then runs alone after the pool.

While you work, run `ci/gate.sh --changed`. It runs only the test files of the plugins that your change
touches. A change under `ci/` or `.github/` runs everything. The structure checks, the skill lint, and the
version check always run, and the summary says when the run was partial. Run the full gate once before the
commit.

## What CI runs

The `ci.yml` workflow has two jobs.

The first job runs these steps in order:

- `ci/validate-plugins.sh`. It discovers `plugins/*/scripts/tests/*-test.sh` and runs `ci/hook-tests/run.sh`.
  It also runs the skill linter and two jira-workflow hook tests, `load-config-test.sh` and
  `key-pattern-test.sh`. Set `HOOK_TESTS=skip` to skip the hook and helper suites.
- `ci/check-version-bumps.sh`. It fails on an unchanged plugin version on pull requests and on `main`.
- The self-tests in `ci/test/`. The workflow names each file. Add a new `ci/test/*-test.sh` to `ci.yml` so
  that CI runs it too. `ci/validate-plugins.sh` fails when the workflow omits a self-test file or names a
  file that does not exist.
- `plugins/docs-audit/tests/run-all.sh` and `plugins/deep/tests/validate.sh`.

The second job pins Bun 1.4.4, Claude Code 2.1.326, and Codex 0.169.0. It runs `claude plugin test` and the
`bun test` of `plugins/jira-workflow/server/protocol.bun.ts` and `dev/jira-workflow/schedules.bun.ts`. It
then runs the smoke scripts `smoke-hosts.py`, `guard-host-smoke.py`, and `read-warning-smoke.py`. The last
one runs real Codex against a scripted model server and needs no credential. It checks that the installed
read hook delivers the read warning to the model. A Codex upgrade that changes hook delivery fails it on
purpose.

A test that passes locally and fails only on a pull request may depend on `GITHUB_EVENT_NAME`. The version
checker compares `HEAD` with the merge base of the target branch on a pull request. Elsewhere it compares
`HEAD` with `HEAD~1`, or with the empty tree in a root commit. The self-test clears both GitHub variables.

## Plugin manifest schema

The validator requires `name`, `version`, `description`, `author.name`, and `author.email`. The `name` must
match the directory name, and the `version` must have the form `X.Y.Z`. The `keywords` field is optional.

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

It provides Jira lifecycle management through agents, hooks, skills, and references. It runs on Claude Code
and on Codex.

**Skills** (19): `jira-align`, `jira-comment`, `jira-create`, `jira-cron`, `jira-done`, `jira-find`, `jira-groom`,
`jira-hierarchy-review`, `jira-pr`, `jira-quality`, `jira-sprint-review`,
`jira-routine`, `jira-setup`, `jira-sprint`, `jira-sprint-plan`, `jira-standup`, `jira-start`,
`jira-transition`, and `jira-work`. `CONTEXT.md` defines the terms
gate skill, engine skill, and handoff. Run `bash ci/lint-skills.sh` after a skill change.
On Claude Code, `jira-find` delegates to the agent `jira-context-analyzer`. On Codex, the skill runs the
same procedure inline from `references/context-analysis.md`.

**Configuration** (placed in the *consuming* project's root, not this repo). Skills find the root with
`jw-config.sh root`, and shell hooks use the same resolver. From a linked worktree, it falls back to the main checkout when the shared file
is absent.

- `.jira-workflow.json` — shared, committed. It sets `jira_projects` and `default_project`, `agile_stance`,
  `points_scale`, `require_epic_link`, `issue_types`, `projects`, `sprint_auto_add`, `branch_excludes`,
  `hierarchy`, and `type_guide_dir`. The legacy single `jira_project` key still reads as a one-entry list.
- `.jira-workflow.local.json` — per-developer: sets `user_prefix` for branch naming. It can also override
  `agile_stance`, `points_scale`, `sprint_auto_add`, and `type_guide_dir` (skills honor these, hooks do
  not). Hooks and skills ignore a `hierarchy` block here. Set `watch_script`, `merge_script`, and
  `codex_offload` here. The merge chain runs `watch_script` to watch the PR, and `merge_script` after the
  merge approval. Also set `routine_environment_id` and `routine_model` for `jira-routine` here. The repository URL
  `github_repo` goes in the shared file. `jira-setup` checks the ignore rules of the consuming repo. It
  offers to add `.jira-workflow.local.json` and `.jira-workflow.cache.json` to its `.gitignore`, and it
  waits for the choice of the user.

`type_guide_dir` is a path relative to the root of the consuming repo. A file in it with the same name as
a guide in `references/issue-types/` replaces that guide as a whole.

**Hook behavior**: on Claude Code, shell hooks fire on three events. The hook module also handles `tool.call` for the guard. `SessionStart` injects the initial context.
`PostToolUse:Bash` validates the commit trailer and detects the branch. `UserPromptSubmit` runs the ambient
context monitor and the session size monitor. Hooks use `$CLAUDE_PLUGIN_ROOT` to find their scripts.
`SessionStart` matches `startup|clear|compact` in `hooks/hooks.json`. The Codex copy, `hooks/codex.json`,
also matches `resume` and uses `$PLUGIN_ROOT`. On a prompt, Codex runs only `context-monitor.sh`. It adds a
pre-call hook and a post-call hook (`server/guard.ts`) for the Atlassian create tool, and a post-call
hook for the Atlassian read tool (the read warning).

`session-size-monitor.sh` reads `transcript_path` from the payload. It asks the model to offer a checkpoint
once for each step of `JW_SESSION_NUDGE_MB` (default 8, `0` turns it off). Worktree snapshots live under
`PLUGIN_DATA/worktrees`, keyed by the Git directory. Without `PLUGIN_DATA`, they use the Git directory, or
`TMPDIR` outside Git. The size and skip flags of a session live in `${TMPDIR:-/tmp}`.

Hooks honor only `user_prefix` and `branch_excludes` from the local config. They always read project-wide
settings (`agile_stance`, `points_scale`, `sprint_auto_add`, `jira_projects`) from the shared file at the
top level. Hooks do not resolve the `projects` block, so team-wide quality gates stay consistent. Skills
perform a full merge, and the local file wins for the settings that it may override. Both readers add the
local `branch_excludes` to the shared list. Skills drop a local `hierarchy` block.
They read `codex_offload`, `watch_script`, and `merge_script` only from the local file.

**Two config readers, on purpose**: `hooks/scripts/load-config.sh` implements the hook semantics above (the
shared file wins for project-wide settings). `scripts/jw-config.sh` implements the skill semantics (full
merge, local wins). A malformed config file, or an invalid project or branch key, makes the `jw-config.sh` commands that read
the config exit 2. The `root` command reads neither file. Shell hooks ignore the bad file or key. Skills call `jw-config.sh` and `scripts/jw-cache.sh` rather than reading
`.jira-workflow*.json` directly. `jira-setup` is the exception: it reads each file before it updates it, to
keep the existing settings. Any skill that calls the helpers needs `Bash` in its `allowed-tools`.
`jw-config.sh resolve-project` rejects an unconfigured project with exit 2, and `key-pattern` builds the
issue-key pattern from the merged project list.

The plugin has more helpers than this file names (`jw-analysis`, `jw-context`, `jw-gh-evidence`,
`jw-parent-walk`, `jw-resolve`, `jw-sections`, and `codex-routine.ts`). `references/helper-scripts.md`
holds the contract of most helpers. Three contracts live elsewhere: `references/analysis-routing.md`
(`jw-analysis`), `references/context-analysis.md` (`jw-context`), and `references/codex-scheduling.md`
(`codex-routine.ts`).

**Per-project and per-issue-type settings**: `projects.<KEY>` overrides `agile_stance`, `points_scale`,
`require_epic_link`, and `sprint_auto_add` for one project, and carries its own `issue_types` map.
`issue_types.<type>.points_scale` overrides the scale for one issue type across every project.

For `points_scale`, resolution runs most specific first: `projects[P].issue_types[T]`, then `projects[P]`,
then `issue_types[T]`, then the flat key, then the built-in default. The other three settings use the
project value, then the flat key, then the default. Project beats type — `projects.API.points_scale: "none"`
wins over `issue_types.Story: "fibonacci"` for `API/Story`, because a project that does not estimate says
so about every type it holds. Specificity beats file: a per-project value in the shared file wins over a
flat value in the local file.

Skills resolve with `jw-config.sh points-scale <issue type> <project>` and `get <key> <project>`, never a
bare `get points_scale`. The project argument is trailing here and leading in `jw-cache.sh`. The two tools
have different contracts.

Two rules follow from that key. Cached field ids and the scale are both keyed by issue type, and only the
issue supplies its type. So a skill that lists issues requests the cached field ids in the first query
(see "Fetching Custom Fields" in `references/conventions.md`). A direct single-issue read that needs type-specific fields fetches the built-in fields first. It then
resolves the field ids for that type and fetches those fields. `issue_brief` requests the known fields of
one issue in a single call and saves the reply. A check of named fields reads that reply through the `Raw:`
line of the brief. An all-fields DoR check uses its own saved discovery reply. And one sprint can hold two scales, which never sum — see "Totals Across Mixed
Scales" in `references/point-scale.md`.

**The cache is a role registry, not a field-definition table**: `fields[project][type][role]` records which
Jira field plays which part — `points`, `sprint`, `epic_link`. Jira custom field definitions are
site-global, so an id alone does not say what a project uses it for. A project-scoped role sits under the
type key `*`, and lookups fall through to it. The sprint role takes only the literal `*` as its type. A
concrete type exits 2. `{"field_id": null}` records a role that the project has no field for. It counts as
a hit, and it stops a `fields: ["*all"]` discovery fetch from repeating forever. `points-field` and
`sprint-field` remain as aliases, and the pre-registry `story_points_field` and `sprint_field` sections
still read, so an existing cache needs no migration.

The cache also holds `issue` records (`issue get|put|set-status|set-parent|set-child-status`), `transition
get|put` (keyed by project, type, source status, and target status), `field ids` (the distinct ids of one
project), `cloud-id`, and `issue-types`. `path` prints the file location. Invalidation is explicit through
`forget`, never a TTL. A field id does not drift. If Jira rejects a cached id, `forget` the mapping and
discover it again.

`sprints[project]` holds the sprints of the last `sprints put`. A new `put` replaces the earlier entry of
the project. `sprints active` selects on `state` and uses `endDate` only as a freshness bound. `endDate` is
the planned end. A sprint stays open until a person closes it. Past that date the lookup reports a miss,
and the caller re-queries. The sprint field carries the whole sprint history of an issue. So the query
that discovers the sprint ID is bounded. It asks for the newest issue (`ORDER BY created DESC`,
`maxResults: 1`). It widens to five when that issue has no active entry. See "Resolving the active sprint"
in `references/helper-scripts.md`. `jira-standup` lists sprint issues by update time.

**The cache write lock is an mkdir lock** (`${CACHE}.lock`, with a pid file), because `flock` does not exist
on macOS. A waiter reclaims a lock whose pid is dead. It also reclaims a lock with no pid file when either
age check expires. It takes over the lock of a live holder only in one case. The lock must be older than
`JW_LOCK_STALE_SECONDS` (default 10), measured from the mtime of the lock. It never counts its own wait. A
queue of waiters would otherwise delete the lock of a live holder and lose a key.

**The DoR check is a script, not an agent**: `scripts/jw-dor.sh` evaluates the five auto-evaluable
Definition of Ready criteria in jq. Its `fields` command picks the request fields, and its `check` command
prints the report that `jira-start`, `jira-quality`, and `jira-work` read. The rules are mechanical, so no
model call is needed. `check` exits 3 for a partial report: fetch all fields and rerun `check --fetched
all` before you use the verdict. It exits 2 for invalid input or config. A recognized label, or a Given and
Then sequence, makes acceptance criteria pass. A gap on acceptance criteria in a non-empty description carries
`second_opinion: true`, so the calling skill can accept the text on review and re-run with `--accept`. The script never
writes the cache and never records an absence. `jira-groom` keeps its own inline rubric, which cites the
contract of the script in `references/helper-scripts.md`.

**Hierarchy alignment is a script plus a skill**: `scripts/jw-align.sh` (`prepare`, `check`, and `merge`)
turns a fetched pile of issues and their ancestors into verdicts, flags, and a stable order. It is a pure
function of the Jira data, the `hierarchy` settings from `jw-config.sh hierarchy`, and `--today`. Without
`--today`, `check` reads the local date, so pass the same date to compare reports across machines. It makes
no Jira call and never writes the cache. The `jira-align` skill fetches the data, following
`references/alignment-fetch.md`, runs the script, and adds judgment: `conflict`, `weak fit`, and `can't
tell`. Judgment is advisory and stays unstored
(`docs/adr/0004-alignment-judgment-is-advisory-and-unstored.md`). An accepted suggestion becomes a Jira
parent link, or a `fit-ok-<parent key>` label for a dismissed `weak fit`. `jira-sprint-plan`, `jira-groom`,
and `jira-start` show alignment. Alignment is advisory during kickoff and planning. Only `jira-groom
--missing parent` filters on it, to the `orphan` verdict.
`hierarchy.*` settings come from the shared file only, so a local file cannot split the results of a team.
Shell hooks do not read them. The mod reads them for `chain_context`.

On an Epic or higher issue, `jira-start` follows `references/container-triage.md` and saves the child
issues. It stops without a ranking when the fetch would exceed four child levels or 500 descendants.
`scripts/jw-rank.sh` ranks the Epics and their leaves before and after the top candidates get a DoR check.
The user can start a leaf or confirm a transition for the container.

`jira-start --through merge` saves each completed step with `scripts/jw-chain.sh`. The `get`, `set`, and
`clear` commands use `JW_CHAIN_DIR`, or `${XDG_STATE_HOME:-$HOME/.local/state}/jira-workflow/chain`. Run
`jw-chain.sh clear <key>` to reset one issue. The chain waits for the user to approve the spec before the
build and the PR before the merge. After the merge, it runs cleanup and `jira-done`.

`jira-done` closes the issue that the user names first. When its upward walk reaches a parent, it runs
`scripts/jw-epic-audit.sh` on the live children, after a complete query finds each child `Done`. The audit
looks up the merged PR of each child by issue key. `JW_GH_EVIDENCE` overrides the helper. The script returns a
PR verdict for each child. `jira-done` uses those verdicts. It compares the acceptance criteria of each
child that has a verified PR. It applies the stance of the parent to a child with no PR. Unreadable
evidence stops the walk. The skill drafts one follow-up issue per parent for deferred work through
`jira-create`.

**The hierarchy review is a script, a mod tool, and a skill**: `scripts/jw-review.sh` has seven commands.
`queries`, `pages`, and `paginate` plan and bound the fetch. A normal page exits 0, and the
final page sets `done`. `paginate` exits 3 and stops the fetch. It has three causes: a repeated cursor on
a non-final page, a non-final page with no new key, and a page count above `ceil(N/50)+2`. The page bound
needs an expected count. Treat exit 3 as an incomplete fetch. `prepare` joins the saved pages. `check`
evaluates them. `prepare`, `check`, `digest`, and `plan` are pure functions of the saved Jira data, the
`hierarchy` settings, `--today`, and, for `plan`, the proposals. The same inputs reproduce the report, so
pin `--today`. `digest` summarizes the report, and `plan` validates proposals
against it. `check` takes four group totals with `--expect` and exits 2 on a difference, so a
dropped page never becomes a smaller report. The groups are containers, children, recent closures, and all
probes combined. The `review_fetch` tool sums the probe counts, and the skill passes all four totals. The `review_fetch` tool of
the mod fetches and saves the pages. The `jira-hierarchy-review` skill reads the digest and writes
proposals that `plan` checks against a closed action vocabulary. This release writes nothing to Jira. The
marker label defaults to `catch-all`, and `hierarchy.review.catch_all_label` in the shared config changes
it. The label `review-ok-<code>` dismisses one finding. `jira-groom` offers the review.
A Claude cloud routine cannot load the mod, so `jira-routine` has no preset for it.
A Codex cloud agent that has the workflow tools can run the hierarchy review (see
`references/codex-scheduling.md`).

**Codex offload.** By default, backlog grooming and hierarchy review send Jira text to a ready Codex
plugin. A developer can opt out in `.jira-workflow.local.json`: `codex_offload.enabled: false` turns it off
for all projects, and `codex_offload.disabled` lists the project keys to exclude. The route stays local whenever the batch, the opt-out policy, the evidence check, or the companion check
fails. A project that opts out, or evidence that does not fit the 32 KiB limit or the retention policy,
keeps the whole batch local. On Claude Code, the route finds the companion through `claude plugin list`.
Both skills locate their routing reference through `$CLAUDE_PLUGIN_ROOT`, so the offload instructions
depend on the Claude plugin root. The main thread prints the route
and runs the companion through Bash. It validates stdout and runs the original local step on failure.
Hierarchy review sends only its checked digest. See `plugins/jira-workflow/references/analysis-routing.md`.

**The plugin is also a mod**: `hooks/hooks.json` lists `hooks/register.ts`, and the modules live in
`hooks/lib/`. The mod has seven tools and one guard. Claude Code registers the tools in every session. A
call acts only in a repo whose root (from `jw-config.sh root`) holds `.jira-workflow.json`.
`issue_brief` summarizes one Jira issue. `review_fetch` fetches the review data. `issue_types` lists the
issue types of a project from the cache (`jw-cache.sh issue-types get|put`, `forget issue-types`, each with
`--site <cloud-id>`), and from Jira on a miss. The read warning adds one hint to a successful `getJiraIssue` read with `view: full`, `view: evidence`, or `fields: ["*all"]`. It
never refuses a call. Codex has the same warning, through a PostToolUse hook in `server/guard.ts`
(`readWarning`). It warns only when `tool_response` is an object with no `isError` or `isError: false`. The guard on `createJiraIssue` denies an issue type that the
project lacks. It refreshes a cached list before it denies a type, and it refreshes again after a failed
create. It fails open: a fault in the guard lets the call pass, so the hook has no `.catch`. The ADR
`docs/adr/0005-the-mod-is-the-only-fetch-path.md` sets the floor of Claude Code 2.1.287 in a terminal. It
also records that an `ANTHROPIC_API_KEY` disables the connectors that the mod calls. CI tests against Claude
Code 2.1.326.

**Codex is a second host**: the same skills run in Codex through `server/` (`bridge.ts`, `guard.ts`,
`runtime.ts`, `schedules.ts`, `protocol.bun.ts`), `hooks/codex.json`, and `codex-mcp.json`. The Codex
manifest selects the shared skills. The launcher starts `server/index.ts` with Bun, under `CODEX_HOME`.
`server/protocol.bun.ts` tests that server. Codex exposes the same seven tools, plus `session_schedule`.
That tool creates, lists, and cancels reminders in a thread. The host supplies the thread. Otherwise pass its UUID in
the `thread` argument. The Codex guard
is stricter than the Claude guard. It denies a create that has no matching type-cache hit or preflight
decision. A decision is single-use and expires after two minutes. Run `issue_types` with `validate_create`
before a cold create. `scripts/codex-routine.ts` needs `OPENAI_API_KEY` for cloud routine calls and
`JW_ROUTINE_AGENT_ID` to create a routine. `references/hosts.md` tells a skill how to find `JW_ROOT` on
either host, and `references/codex-data-bridge.md` describes how the tools and the create guard work in
Codex.

A change to a tool or to the guard needs a check on both hosts. Run `claude plugin test`, the `bun test`
files, and the CI smoke scripts in `dev/jira-workflow/` (`smoke-hosts.py`, `guard-host-smoke.py`, and
`read-warning-smoke.py`). Before
a release, also run the live check `bash dev/jira-workflow/smoke-mod.sh PROJECT`. `smoke-codex-offload.sh`
can make a paid call.

**Two Atlassian connectors, one set of skills**: the V2 connector (`claude.ai Atlassian MCP`) replaced the
V1 connector (`claude.ai Atlassian`), which stops working on 2027-03-01
(`references/atlassian-connector.md`). A call of the mod starts with the V2 server. It falls through to the
V1 server only when V2 reports that no MCP tool is connected. It keeps no state (`hooks/lib/jira.ts`). The
guard matches both create tools and reads `issueType` as well as `issueTypeName`. A skill names an
operation by its bare name, never by a prefixed tool name, and `references/atlassian-connector.md` maps the
operations that differ. The Atlassian and mod tools are deferred, so
`jira-start`, `jira-done`, `jira-create`, `jira-pr`, and `jira-work` open with one `ToolSearch` call. The skill lists the
bare names, and the model selects the full names from its deferred tool list. The same skills read the cloud ID with
`jw-cache.sh cloud-id get`. `ci/lint-skills.sh` checks both. Two differences bite quietly. The V2 type listing has no `hierarchyLevel`. So on a
Jira fetch, the `issue_types` tool probes one issue of each non-subtask type that lacks a level. And the V2
connector files a custom field under `fields.customFields`, by label, and omits a field that has no value.
`jw-dor.sh` lifts the fields. Pass `--omitted-is-unset` when the saved reply has a top-level `issues` key.
`claude plugin test` cannot catch an engine error, so run `bash dev/jira-workflow/smoke-mod.sh PROJECT`
before each release. The reasons are in `docs/adr/0005-the-mod-is-the-only-fetch-path.md`.

**The mirror ranks and never decides**: `similar_issues`, `parent_candidates`, `chain_context`, and
`superseded_scan` read a mirror of every project in `jira_projects`. The mirror is a person's copy of the
issues. Jira stays the record. It lives in the config directory of the host, outside every consuming repo:
`jira-workflow/mirror/<cloudId>/<PROJECT>/` under `$CLAUDE_CONFIG_DIR` or `~/.claude`, and under
`${CODEX_HOME:-$HOME/.codex}` on Codex. A worktree with its own committed config keeps its own root, so an
in-repo mirror would rebuild once for each worktree. The config directory can itself be a git repo, so
`writeMirror` puts a `.gitignore` of `*` in the mirror root when none exists. It keeps an existing
`.gitignore`.

`similar_issues`, `parent_candidates`, and `superseded_scan` rank by BM25 in TypeScript. `chain_context`
ranks nothing. A ranking is text similarity. The model judges hierarchy fit, as ADR 0004 requires. A person
decides whether issues duplicate or supersede one another. Every answer shows the sync time of each mirror
it read. A query keeps up to `MAX_TERMS` (24) distinct terms: terms in the index first, then the rarest.
So `jira-create` passes the drafted summary alone. `parent_candidates` queries with the summary and the
description of the issue. It prefers the mirror and reads Jira on a miss. A mirrored description has a cap
of 4,000 characters. It keeps `QUERY_TERMS` (100, in `parents.ts`).

A sync publishes the shards of a new generation before `meta.json`, and it keeps the previous generation.
The generation name is a millisecond timestamp, so concurrent writers can collide on it.
A reader one generation behind keeps its shards. A reader two generations behind can lose them. After a
failed sync, a tool uses the last readable mirror and shows its age. A partial result lists the
projects that it omits. A tool returns an error when all mirrors fail, or when the call needs a project
with no readable mirror. The `mirror` keys come from
`jw-config.sh mirror`, where local wins: `max_age_hours` (12), `similar_threshold` (0.6),
`superseded_after_days` (180), and `superseded_threshold` (0.45). To rebuild a mirror, delete its directory.

**`agile_stance` values**:

- `textbook` blocks a start on DoR gaps. The user can override a DoD block on the issue that they close
  directly. The parent walk keeps its mandatory stops.
- `pragmatic` warns only. It is the default.
- `structural` enforces the format only.

## docs-audit plugin

A convergence audit of the docs of a plugin marketplace repo. Five detection sub-agents run per iteration.
Detectors mark a fix as mechanical only in human-facing docs. The writer checks each target against the
operational denylist. The run ends with one GitHub issue. Each detector writes JSONL for one category.
`references/detection-categories.md` defines the checks and `references/finding-schema.md` defines the
output. The plan detector writes an empty file unless the config sets a planning path.

**Stopping rule**: the run checks convergence once per iteration. It finishes after two consecutive
iterations with zero findings and zero fixes, or at the configured limit, when it reports `TIMEOUT`.

**Configuration** (in the *consuming* repo's root): `.docs-audit.json` — shared, committed;
`.docs-audit.local.json` — gitignored. Local wins, arrays replace. Defaults: `label="doc-audit"`,
`loop_mode="auto"`, `max_iterations=10`, `extra_audit_paths=[]`, `extra_operational_paths=[]`, and
`custom_linter=null`. Invalid JSON or a non-object config is fatal. The audit commits and opens issues, so it
should not run under a config that nobody wrote. Start `/docs-audit` at the
marketplace root. It adds and commits the missing ignore entries for `.docs-audit/` and
`.docs-audit.local.json`.

**Helper scripts**:
- `scripts/load-config.sh` returns the merged settings.
- `scripts/match-denylist.sh` is the operational read-only gate. Note the inverted exit convention: 0
  means *denied*.
- `scripts/iterate.sh` owns run state, auto-fix application, and convergence.
- `ensure-label.sh` and `create-issue-fallback.sh` wrap `gh`.

 The first three source `scripts/repo-root.sh` and `cd` to the repo root, so
config, `.docs-audit/state/`, and the repo-relative paths in `findings.jsonl` share one anchor. See
`plugins/docs-audit/references/helper-scripts.md`.

`iterate.sh` applies a fix only when the matcher exits 1. Each category commit stages its fixed paths and
commits the whole index, so it also holds any change that was already staged. After an interruption, the
script resumes after the last summarized iteration. It archives a run whose metadata is more than 24 hours
old. The skill uses `gh` for labels. It creates the issue through GitHub MCP and falls back to `gh` when
that tool is unavailable.

**`match-denylist.sh` reads config directly** rather than through `load-config.sh`, on purpose: it
union-merges `extra_operational_paths` across the shared and local files where `load-config.sh` replaces.
For a denylist, a local override must be able to add protection and never strip it. The matcher warns and
ignores an unparsable denylist from one file, and it keeps the valid additions of the other file. It does
not validate individual patterns.
Keep the base patterns in `match-denylist.sh` and in `references/operational-paths.md` in sync.

**`references/audit-prompt.md` is a template**, not a document to run as-is. It carries
`__DOCS_AUDIT_SCRIPTS__` and `__DOCS_AUDIT_REFS__` placeholders that SKILL.md Step 5 substitutes with
absolute paths before dispatch. In `auto` mode, the skill uses Ralph-loop when it is installed and runs the
same prompt inline otherwise. The Stop hook of Ralph-loop re-feeds the body outside the context of the
skill, where neither `CLAUDE_PLUGIN_ROOT` nor a marketplace-relative path resolves.

**Tests** live in `plugins/docs-audit/tests/` and run via `tests/run-all.sh`. Run `make docs-audit-test`
locally. Name a new suite `test-*.sh`, so that the runner finds it. The workflow `.github/workflows/ci.yml`
wires the runner in directly, not through the `*/scripts/tests/*-test.sh` discovery glob of
`ci/validate-plugins.sh`.

## deep plugin

Structured profession research and topic deep dives. It has seven skills: `deep-workflow`,
`deep-profession`, `deep-persona`, `deep-blueprint`, `deep-checklist`, `deep-research`, and
`deep-generate`. New profession profiles go under `<output_dir>` (default `research/`). Research reports go
under `<output_dir>/research/`. A profile update writes to the path that `--from` supplies.

**Configuration** (in the *consuming* project's root): `deep.json` — shared, committed; `deep.local.json` —
per-developer, so add it to the `.gitignore` of the consuming project. Full merge, local wins. Unlike
jira-workflow, this plugin has no hooks, so one config reader covers it.

**Helper scripts**: `scripts/deep-config.sh` resolves settings (including the flag > config > default
precedence for `--depth` and `--live`). `scripts/deep-artifact.sh` owns slug derivation, artifact paths,
and every profile write. It also has `component-path`, which resolves where a *generated component* lands
(marketplace plugin, project `.claude/`, user `~/.claude/`, or a named directory). Never hand-write a
component path in a skill. `scripts/deep-workflow.sh` owns run state for `deep:deep-workflow`: one manifest
per run at `<output_dir>/.deep-workflow/<slug>.json`. `init` exits 3 for an unfinished run. Resume it with
`--resume <slug>`. A new run with the same slug archives the completed manifest. `put-block` replaces one
section of a profile, preserves the sibling sections, and refreshes `generated_at`. That is what keeps
`deep:deep-persona` from clobbering the section that `deep:deep-blueprint` wrote. Skills call these scripts
rather than reading `deep.json` or hand-merging JSON. All three require `jq`. For commands, read
`plugins/deep/references/helper-scripts.md`. The JSON schemas are in `profession-profile-schema.md` and
`research-report-schema.md`, and the Markdown layout is in `output-formats.md`.

**`deep-workflow` invokes, it does not inline**: it is the only skill in this plugin that carries `Skill`
in `allowed-tools`. It deliberately breaks the inline-by-reference precedent of `deep-profession`.
`Skill` returns no value, so the artifact path arrives on an `ARTIFACT:` line that the sub-skill prints
under `--in-workflow`. A research item without an `ARTIFACT:` line is skipped. `deep-generate` reports what
it wrote on a `COMPONENT:` line, and it prints `COMPONENT: none` when it writes no file. The workflow
re-reads its manifest after every sub-skill rather than relying on recall. See
`docs/adr/0003-deep-workflow-invokes-sub-skills.md`.

**Tests**: the validator runs the config, artifact, and workflow tests under `plugins/deep/scripts/tests/`.
CI also runs the structural check `plugins/deep/tests/validate.sh`.

## sentinel plugin

Turns a session into a named watcher for other Claude Code sessions on the same machine. It tries to
announce its purpose and hand-off scope to each new session that passes its filters, and it skips ephemeral
ones. Peers can become unreachable before delivery.

**Registry** (shared across the projects of one user): `~/.claude/sentinels/registry.json`. Override the
file with `SENTINEL_REGISTRY` or its directory with `SENTINEL_REGISTRY_DIR`. Manage it only through
`scripts/registry.sh`. It has seven commands: `register`, `deregister`, `touch` (heartbeat), `update`,
`list`, `get`, and `get-by-name`. `update` patches several fields. It reports whether peers need a
re-announcement, which happens when the purpose, scope, or session reference changes. `get-by-name`
finds the registration that `sentinel-start` can resume under the same name after its session ends. A `SessionStart` hook (`startup`, `clear`,
and `compact`) reads the file directly. It shows each registered sentinel with the age of its heartbeat,
so any new session sees active sentinels even if the push announcement missed it.

**Session discovery uses `claude agents --json`, not `ListAgents` text**: `scripts/list-sessions.sh` wraps
it for a stable `sessionId` and a `cwd` per session. `cwd` is the real ephemeral-session signal.
claude-mem's internal observer-session housekeeping runs under a `*.claude-mem/observer-sessions/*`
directory, whatever name it currently shows. So `scripts/skip-session.sh` checks `cwd` first. For every
other named session, `scripts/skip-pattern.sh` checks a name regex (the defaults, or the patterns in
`SENTINEL_SKIP_PATTERNS`). Filtering by `sessionId` also survives a mid-session rename that would break a
name-based lookup.

**The watcher filters before an event exists, not after**: `scripts/watch-real-sessions.sh` polls
`list-sessions.sh` every three seconds by default and tracks session ids. It emits one JSON object for each
new peer that passes the filter, so an ephemeral session never costs the calling model a turn. Keep one
monitor for each known-sessions file. At its 30-minute expiry, run `scripts/sentinel-cycle.sh` and rearm the
monitor. `sentinel-cycle.sh` is the one-shot cycle (list, diff, classify, persist, heartbeat). It also
serves the initial announce-to-everyone-existing pass. `scripts/compose-intro.sh`,
`scripts/compose-outro.sh`, and `scripts/reannounce-targets.sh` round out the announce, shutdown, and
re-announce paths.

**Skills**: `sentinel-start` starts the watch (see `plugins/sentinel/skills/sentinel-start/SKILL.md` for the
full cycle). `sentinel-list` shows the registrations with their heartbeat ages. `sentinel-stop` sends the
`compose-outro.sh` notice before it deregisters.

**Tests**: the validator runs the tests for `registry`, `skip-pattern`, `skip-session`,
`reannounce-targets`, and `watch-real-sessions` under `plugins/sentinel/scripts/tests/`.

## codex-watch plugin

The `codex-jobs` monitor starts with each interactive session. It checks the enabled Codex companion every
15 seconds and reports job events in that session. Enable `codex@openai-codex`, and install Bash, jq,
Perl, and Node.js. The monitor exits silently when it cannot find the companion. `monitors/monitors.json`
starts `scripts/watch-codex.sh`. The first poll reports the running jobs. Later polls report completions,
failures, ten-minute stalls, five consecutive poll failures, and recovery. The watcher keeps its session
state in `CODEX_WATCH_DIR` when it is set. Otherwise it uses a session directory under
`CLAUDE_PLUGIN_DATA`, which defaults to `~/.claude/codex-watch`. `scripts/take-lock.pl` stops a
second watcher for the same session. The validator runs `scripts/tests/watch-codex-test.sh`, which sets
`CODEX_COMPANION` to the local fixture `fake-companion.sh`.
