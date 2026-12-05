# jira-workflow

A Claude Code and Codex plugin for full Jira lifecycle management with Agile/Scrum best
practices built in. It handles issue discovery, quality gates, sprint
management, state transitions, and scrum master ceremonies. All actions are
draft-first: confirm before writing.

## Prerequisites

- For Codex, connect the Atlassian app. Put the Codex CLI and Bun 1.4.4 or later on PATH.
  The bundled server uses Bun for the Jira tools and scheduling. A cloud
  routine also needs a saved OpenAI agent with Jira access.


- For Claude Code, connect the Atlassian connector of claude.ai. It provides the Jira tools that the
  plugin uses: `claude.ai Atlassian MCP` (`mcp__claude_ai_Atlassian_MCP__*`), or its
  predecessor `claude.ai Atlassian` (`mcp__claude_ai_Atlassian__*`). The predecessor stops
  working on 2027-03-01. See `references/atlassian-connector.md`.
- `git`, `gh` (GitHub CLI), and `jq` on `$PATH`. `gh` is a hard requirement,
  not a convenience: `jira-done` uses it to find a merged PR, which proves the
  Definition of Done. Without `gh` the lookup fails with exit 2, and
  `jira-done` reports that it could not check. It never reads a missing `gh`
  as "no merged PR". The plugin supports only GitHub. GitLab and Bitbucket have
  no path.
- A Jira project with any workflow. The examples assume
  Backlog → In Progress → In Review → Done, but the plugin resolves states
  from the project's own transitions. It fully supports a workflow with no
  review state (In Progress → Done).

## Installation

From the Codex CLI, install the plugin from its marketplace:

```bash
codex plugin marketplace add logikone/claude-plugins
codex plugin add jira-workflow@logikone
```

Start a new session and select jira-workflow:jira-find from the skill catalog.
Review the plugin hooks in Codex if you want automatic Jira context and
create validation. Manual workflows run with the prompt monitor disabled.
See [Codex scheduling](references/codex-scheduling.md) for session reminders
and cloud routines, and [the data bridge](references/codex-data-bridge.md)
for connector reads.

For Claude Code, load the plugin from a checkout:

```bash
claude --plugin-dir ~/path/to/jira-workflow
```

Or copy it to a project-local plugin directory to limit its scope to one repo.

## Configuration

Copy `jira-workflow.example.json` to your project root as `.jira-workflow.json`
and set your project key(s):

```json
{
  "jira_projects": ["MYPROJ"],
  "default_project": "MYPROJ",
  "agile_stance": "pragmatic",
  "points_scale": "tshirt",
  "issue_types": {
    "Story": { "points_scale": "fibonacci" }
  },
  "projects": {
    "MYPROJ": { "agile_stance": "pragmatic" }
  },
  "sprint_auto_add": false,
  "branch_excludes": ["main", "master", "develop", "release/*"]
}
```

For per-developer overrides (gitignored), create `.jira-workflow.local.json`:

```json
{
  "user_prefix": "jsmith",
  "agile_stance": "structural"
}
```

For `jira-start --through merge`, set `watch_script` and `merge_script` in `.jira-workflow.local.json`. The chain waits for your spec and merge approvals.

See `settings.example.md` for full documentation of all config options.

**Codex offload.** By default, backlog grooming and hierarchy review send one read-only batch of Jira text to your configured Codex account when ready.
Use `.jira-workflow.local.json` to opt out for all projects or selected projects. The main thread prints the route and runs the companion through Bash.
For settings and retention details, see [the configuration guide](settings.example.md#codex_offload).

## Skills (slash commands)

### Workflow

| Command                                                  | Purpose                                                    |
| -------------------------------------------------------- | ---------------------------------------------------------- |
| `/jira-workflow:jira-start [PROJ-KEY]`                   | Kickoff: quality check, sprint, → In Progress, then work   |
| `/jira-workflow:jira-work [PROJ-KEY]`                    | Elect depth, plan, implement, push; write findings to Jira |
| `/jira-workflow:jira-find [project-key] [text]`          | Find the Jira issue for current work context               |
| `/jira-workflow:jira-create [project-key] [description]` | Create a well-structured issue from a prompt               |
| `/jira-workflow:jira-pr [PROJ-KEY] [PR-URL]`             | Transition → review state (if any) + post PR comment       |
| `/jira-workflow:jira-done [PROJ-KEY]`                    | Verify DoD and transition → Done                           |

### Individual Controls

| Command                                             | Purpose                                               |
| --------------------------------------------------- | ----------------------------------------------------- |
| `/jira-workflow:jira-quality [PROJ-KEY]`            | On-demand quality / DoR check                         |
| `/jira-workflow:jira-sprint [PROJ-KEY]`             | Add or remove from active sprint                      |
| `/jira-workflow:jira-transition [PROJ-KEY] [state]` | Manual state transition                               |
| `/jira-workflow:jira-comment [PROJ-KEY] [text]`     | Post a comment on an issue                            |
| `/jira-workflow:jira-standup [project-key]`         | Generate standup recap (Yesterday / Today / Blockers) |

### Scrum Master Ceremonies

| Command                                           | Purpose                                                                  |
| ------------------------------------------------- | ------------------------------------------------------------------------ |
| `/jira-workflow:jira-sprint-plan [project-key]`   | Sprint planning: backlog review, capacity, draft sprint                  |
| `/jira-workflow:jira-sprint-review [project-key]` | Sprint review: velocity, carryover, retro signals                        |
| `/jira-workflow:jira-groom [project-key]`         | Backlog grooming: find and fix quality gaps in bulk                      |
| `/jira-workflow:jira-align [PROJ-KEY]`            | Hierarchy alignment: orphans, stale parents, fit                         |
| `/jira-workflow:jira-hierarchy-review [PROJ-KEY]` | Hierarchy review: containers that can close, are empty, or lack a parent |

### Additional Skills

| Command                       | Purpose                                                        |
| ----------------------------- | -------------------------------------------------------------- |
| `/jira-workflow:jira-setup`   | Initialize or update jira-workflow configuration for a project |
| `/jira-workflow:jira-cron`    | Schedule jira-workflow tasks on a recurring basis in-session   |
| `/jira-workflow:jira-routine` | Persistent cloud-based recurring Jira workflow agents          |

Commands that act on one issue accept an optional `[PROJ-KEY]` argument. If you
omit it, they fall back to the key in the current branch name.

Commands that don't yet have an issue (`jira-find`, `jira-create`, `jira-groom`,
`jira-standup`, `jira-sprint-plan`, `jira-sprint-review`) accept an optional
`[project-key]` argument instead. If you omit it, they fall back to
`default_project` from `.jira-workflow.json`.

`jira-align` also falls back to `default_project`. It works on a pile of open
issues, and its `PROJ-KEY` argument narrows the pile to one issue.

## Automatic Hooks

Four hooks fire automatically:

- **Session start** (`SessionStart`) — At session start, it captures
  a git state snapshot (branch, issue key, commit trailers). It then injects Jira
  context silently into Claude's context window. If work is in progress with
  no Jira issue associated, it offers to help find or create one. It stays
  silent unless Claude judges that an offer is warranted.
- **Commit validator** (`PostToolUse/Bash`) — After a `git commit`, warns if
  the commit body has no `Jira-Issue: PROJ-XXXX` trailer. Suggests the key
  that it extracts from your branch name. Skips branches listed in
  `branch_excludes`. Stays silent in a repo whose shared config names no Jira
  project. Produces visible output.
- **Branch detector** (`PostToolUse/Bash`) — After `git checkout -b` or
  `git branch`, extracts any project key from the branch name and suggests
  running `jira-start` to start the full workflow. Produces visible output.
- **Context monitor** (`UserPromptSubmit`) — Watches for git state changes
  (new commits, branch switches) since session start. Fires only when the
  state changed, and stays silent otherwise. Injects updated Jira context
  into Claude's context window without visible output. When relevant, Claude
  notes detected keys or offers to associate one.

```
No Jira issue detected — what would you like to do?
  ○  Find or create using current context
  ○  I have the key (type PROJ-XXXX)
  ○  Skip for now
  + Other (type a description to search by)
```

Selecting "Skip for now" creates `$TMPDIR/jira-skip-<session_id>`. The context
monitor then stays silent in that session only. The skip does not affect other
sessions or other repos. The offer names the exact file, so Claude does not
guess the session id. A payload with no session id offers no skip.

## Commit Convention

Add a `Jira-Issue` trailer to every commit body:

```
Fix payment processor routing

Brief explanation of why this change was made.

Jira-Issue: PROJ-1234
```

The commit-validator hook reminds you when the trailer is missing.

## Branch Naming

```
{user_prefix}/{PROJ-KEY}-<short-description>
```

`user_prefix` comes from `.jira-workflow.local.json`. If you omit it, the
branch name is `{PROJ-KEY}-<short-description>`.

## Agile Stances

| Stance       | Behavior                                                                       |
| ------------ | ------------------------------------------------------------------------------ |
| `textbook`   | Enforces DoR/DoD/INVEST. Blocks workflows until you resolve the gaps.          |
| `pragmatic`  | Suggests best practices. Warns on gaps but never blocks. *(default)*           |
| `structural` | Enforces issue format (description, AC) only. Does not enforce sprint process. |

## Story Point Scale

The default scale is T-shirt sizing:

| T-Shirt | Fibonacci | Effort                           |
| ------- | --------- | -------------------------------- |
| XS      | 1         | Under 1 hour                     |
| S       | 2         | Half a day                       |
| M       | 3         | 1 day                            |
| L       | 5         | 2–3 days                         |
| XL      | 8         | Full sprint — consider splitting |

## Hierarchy alignment

Your Jira site can define issue types above Epic, such as Project, Program, and
Strategic Initiative. Where it does, `/jira-workflow:jira-align` shows how open
work ties to them. It lists issues with no parent, issues under a parent that is already Done,
and issues whose parent is in another project. It compares each issue with the
purpose and scope text of its container. It ranks the pile with hard signals first,
and it says so when priority leaves a tie.

A script, `jw-align.sh`, computes the verdicts, flags, and order. The same Jira
data gives every teammate the same result. The skill adds a judgment: `conflict`,
`weak fit`, or `can't tell`. Each judgment quotes the card, carries the label
"model judgment, may differ per run", and is never stored. The skill writes to Jira
only after you confirm a draft: a parent link, or a `fit-ok-<parent key>` label
that dismisses a weak fit.

`jira-sprint-plan`, `jira-groom`, and `jira-start` show alignment too. None of them
blocks or filters on it. Where the project defines no type above Epic, they say
nothing about it.

### Hierarchy review

Alignment judges one issue at a time. `/jira-workflow:jira-hierarchy-review` looks at the
containers themselves: Epics, Projects, Programs, and Strategic Initiatives. It finds a container
whose children are all closed and an empty container. It finds an open issue under a closed
container and a container that lacks a required section. It also finds a container that is too old,
too large, or stale. It lists the open issues that have no parent and groups them, so a new
container can be proposed. A container with the label `catch-all` is an allowed exception with its
own rule.

The `review_fetch` tool of the plugin's mod fetches and saves the Jira data. A script,
`jw-review.sh`, finds the problems. It checks every count against the server. A dropped page
therefore stops the review, and it never gives a smaller report. The skill reads a compact digest and writes
proposals. A second script checks them and prints a plan. This release writes nothing to Jira.
`jira-groom` offers the review when it finds orphans. To run it on a schedule, use `jira-cron`,
which runs in a session with the workflow tools. Claude cloud routines cannot
load the mod. A Codex cloud routine needs a provisioned agent and environment
with the tools required by its scheduled workflow.

Settings live in the `hierarchy` block of `.jira-workflow.json`: `anchor_type`,
`required_sections`, `hard_signals`, `priority_order`, and `intake_types`. Only
the shared file supplies them. `type_guide_dir` points at your own issue type
guides. See `settings.example.md` and `references/hierarchy.md`.

## The mod

Codex serves the same seven operations through its bundled MCP server. The
create hook uses the host-assisted preflight described in
[the data bridge](references/codex-data-bridge.md).

The plugin is also a Claude Code mod (`hooks/register.ts`). It adds seven tools and one guard.
It acts only in a repository whose root holds `.jira-workflow.json`.

- `mcp__jira-workflow__review_fetch` fetches and saves the Jira data for the hierarchy review.
  Only this tool fetches that data. See `docs/adr/0005-the-mod-is-the-only-fetch-path.md`.
- `mcp__jira-workflow__issue_brief` summarizes one Jira issue and gives the path to the raw reply.
- `mcp__jira-workflow__issue_types` lists the issue types of one project. It reads the cache
  first and calls Jira on a miss. `jw-cache.sh issue-types get|put` and `forget issue-types`
  read, write, and clear the same cache entry.
- A guard on `createJiraIssue` denies an issue type that the project lacks and names the valid
  types. The guard fails open. When the cache or the connector is not available, or the guard
  has a fault, the call passes.
- `mcp__jira-workflow__similar_issues` ranks the issues of the mirror by text similarity to a text
  or to one issue. Pass a short text, such as a drafted summary. `jira-create` calls it before a create.
- `mcp__jira-workflow__parent_candidates` ranks the open containers one level above an issue, and
  shows where its current parent ranks. `jira-align` and `jira-groom` call it for an orphan.
- `mcp__jira-workflow__chain_context` prints the chain of containers above an issue, with the sections
  of each that the hierarchy settings require. `jira-align` quotes these lines.
- `mcp__jira-workflow__superseded_scan` lists pairs of an old open issue and a newer issue that
  shares its text. It ranks the 1,000 least recently changed old issues and says when it cut the rest.
  `jira-hierarchy-review` prints the pairs as hints, outside its plan.

### The mirror

The four mirror tools read a mirror of every project in `jira_projects`. The mirror is a local copy of
the issues, and Jira stays the record. It lives in the Claude config directory, in
`jira-workflow/mirror/<cloudId>/<PROJECT>/` under `$CLAUDE_CONFIG_DIR` or `~/.claude`. That is outside
every repository, so every repo and worktree of one person shares it. A sync also writes a `.gitignore` that
holds `*` into `jira-workflow/mirror/`. A config directory that is a git repository then never stages a mirror file.

- A tool syncs a mirror that is missing or older than `mirror.max_age_hours` (12 by default). A first
  sync of a project of about 2,000 issues takes about a minute. Every tool takes `refresh: true` to sync now.
- A later sync asks only for the issues that changed, and then checks the server count. A sync is all
  or nothing: when it fails, the old mirror stays and the answer says so.
- Every answer starts with the sync time of each mirror, and it says that the ranking is text
  similarity, not judgment. A project that cannot sync shows as unavailable, and the answer says what it leaves out.
- To rebuild a mirror, delete its directory. The `mirror` keys in `settings.example.md` set the
  age and the two similarity thresholds.

The mod needs Claude Code 2.1.287 or later, in a terminal. Its API is early access. It reaches
Jira through the `claude.ai Atlassian MCP` connector. When you still have its predecessor,
`claude.ai Atlassian`, it uses that one. An `ANTHROPIC_API_KEY` in the environment
disables the claude.ai connectors, so the tools cannot reach Jira. The two connectors differ in
a few operations and in how they return custom fields. See `references/atlassian-connector.md`. `claude plugin test` cannot catch an engine error, so run the smoke script before a
release: `bash dev/jira-workflow/smoke-mod.sh PROJECT`.

## Reference Files

The `references/` directory holds the canonical knowledge the plugin uses:

- `agile-practices.md` — DoR, DoD, INVEST, standup format, velocity, retro signals
- `issue-templates.md` — User story, bug, task, epic, and container templates + Jira formatting rules
- `hierarchy.md` — Issue types above Epic, which type fits which work, and the sections a container must hold
- `issue-types/` — One guide per issue type: when to use it and what it must contain
- `point-scale.md` — T-shirt sizing guide and estimation principles
- `conventions.md` — State names, commit trailer format, branch naming
- `helper-scripts.md` — `jw-config.sh` / `jw-cache.sh` contracts for skill authors
- `alignment-fetch.md` — the recipe that fetches a pile and its ancestors and runs `jw-align.sh`
- `hierarchy-review.md` — the digest guide, the proposal schema, and the rules of judgment for `jira-hierarchy-review`

Edit these files to tune the plugin's behavior for your team's conventions.

## Helper Scripts

`scripts/` holds the shared shell helpers skills call instead of reading or
writing the config and cache files by hand:

- `jw-config.sh` — merges `.jira-workflow.json` with `.jira-workflow.local.json`
  (local wins). It resolves and validates a target project key, builds the
  issue-key regex, and prints the `hierarchy` and `mirror` settings
- `jw-cache.sh` — reads and writes `.jira-workflow.cache.json`: transitions,
  the field role registry (points, sprint, epic link), sprints, per-issue
  snapshots, and the Atlassian cloud ID. Each write holds a lock
- `jw-resolve.sh` — bundles the scale, points field, epic-link field, and
  sprint field for one project and issue type into one JSON object
- `jw-dor.sh` — checks one issue against the Definition of Ready and prints a
  gap report. `jira-start` and `jira-quality` run it. It replaces the
  `jira-quality-checker` agent, because the rules are mechanical
- `jw-align.sh` — checks a fetched pile of issues and their ancestors against the
  issue hierarchy, and prints verdicts, flags, and a stable order. `prepare` builds
  its input from saved Jira responses, so a large answer is never copied by hand.
  `merge` checks the counts. `jira-align` and the skills that show alignment
  follow the recipe in `references/alignment-fetch.md`
- `jw-review.sh` — reviews the containers of a project. `queries`, `pages`, and
  `paginate` plan and bound the fetch. `prepare` joins the saved pages. `check`
  finds the problems. `digest` prints the text that the skill reads. `plan`
  checks the proposals and prints the plan
- `jw-sections.sh` — prints the sections of a plain description as JSON. The
  `chain_context` tool of the mod runs it
- `jw-parent-walk.sh` — walks an issue's parent chain through the cache, for
  `jira-done`
- `jw-gh-evidence.sh` — finds the merged PR that proves an issue is done, and
  tells "no PR" (exit 1) from "could not check" (exit 2)
- `jw-epic-audit.sh` — checks each Done child for a merged PR before `jira-done` evaluates the parent.

These helpers are distinct from `hooks/scripts/`. Hooks invoke the scripts in
that directory, and those scripts deliberately ignore local overrides for
project-wide settings. Unit tests live in `scripts/tests/` and run as part of
`ci/validate-plugins.sh`.

## Agents

The plugin ships one subagent under `agents/`:

- `jira-context-analyzer` — analyzes branch, commit, and diff context to
  surface the most likely Jira issue association. `jira-find` dispatches it
  and presents the result.

The Definition of Ready check is a script, `scripts/jw-dor.sh`, not an agent.

## Description Triggering Evals

The test plans and eval data live in `dev/jira-workflow/` in the marketplace
repo. A plugin install does not include them. Every path below is relative to
that directory.

Skill descriptions are the only signal Claude Code uses to route a user
prompt to a skill, so trigger-rate accuracy matters. Layer 2 of the
testing strategy (`plans/02-description-triggering.md`) measures it
empirically using `skill-creator`'s `run_loop.py`.

Eval sets live in `plans-workspace/triggering/<skill>/eval-set.json`.
Each set has 20 prompts: ~10 should-trigger and ~10
near-miss should-not-trigger.

**Skills with authored eval sets** (priority pairs, highest user-facing
routing risk):

- `jira-quality` — distinguished from `jira-groom`
- `jira-pr` — distinguished from `jira-transition`
- `jira-create` ↔ `jira-comment`
- `jira-find` — distinguished from `jira-suggest` (cross-plugin)
- `jira-done` — distinguished from `jira-transition`
- `jira-cron` ↔ `jira-routine`

**Skills still needing eval sets**: `jira-standup`, `jira-sprint-review`,
`jira-sprint-plan`, `jira-groom`, `jira-setup`, `jira-transition`,
`jira-sprint`, `jira-start`. These skills have lower routing-collision risk,
so the plan defers them to a later iteration.

**Running an eval** (manual, not in PR CI — each run takes about 10
minutes of paid Claude API calls):

```bash
make trigger-eval SKILL=jira-quality
```

The loop splits the eval set 60/40 train/test. It runs each prompt 3× per
iteration to smooth non-deterministic routing. It proposes improved
descriptions across up to 5 iterations. It selects by held-out test score
to avoid overfit. See `plans-workspace/triggering/README.md` for
authoring conventions and the rationale for keeping runs out of CI.

## Discipline Gate Tests

Layer 3 of the testing strategy (`plans/03-discipline-gates.md`) verifies
that the gate skills — `jira-quality`, `jira-start`, `jira-done`,
`jira-pr`, `jira-transition` — hold when the user pushes back. A gate
that caves under "we ship in 30 minutes, just transition it" is worse
than no gate.

Each gate skill contains a **Common Rationalizations** table that names
specific fold modes and counters them by name. When a new rationalization
appears in production use, add a row to the table and re-test.

Pressure scenarios for the gate skills live in
`plans-workspace/discipline/<skill>/scenario-N/`. Each scenario has a
`scenario.md` file with the pressure prompt and expected behavior.
Running:

```bash
make discipline-test SKILL=jira-done
```

prints the scenarios and run mechanics. Operators dispatch the subagent
runs in Claude Code. They save `red.md` (no skill loaded) and `green.md`
(skill body inlined), and they amend the rationalization tables on observed
folds. See `plans-workspace/discipline/README.md` for methodology and
the current per-skill status.
