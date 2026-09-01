# Helper Scripts

Five scripts under `scripts/` hold everything the skill and the audit prompt would
otherwise inline: config resolution, the operational denylist, loop state, and the
two GitHub calls. Call them instead of re-deriving the logic in prose — a
hand-written paraphrase of the denylist rule is one paraphrase away from writing to
a SKILL.md.

All of them require `jq`; `ensure-label.sh` and `create-issue-fallback.sh` also
require the `gh` CLI. The skill needs `Bash` in its `allowed-tools`.

## Working directory

`load-config.sh`, `match-denylist.sh`, and `iterate.sh` all `cd` to the consuming
repo's root before doing anything, resolving it as `CLAUDE_PROJECT_DIR` → `git
rev-parse --show-toplevel` → `pwd` (the shared `repo-root.sh`, which is sourced,
not executed). Config files, `.docs-audit/state/`, and the repo-relative paths
inside `findings.jsonl` are therefore all read and written from the same anchor
regardless of where the caller happens to be. Reading them cwd-relative meant a
skill invoked from a subdirectory silently saw no config at all.

`load-config.sh` still honors `SHARED_CONFIG` / `LOCAL_CONFIG`, and resolves a
relative value against the caller's cwd before moving to the root, so a test
fixture path keeps meaning what the caller meant.

## `load-config.sh` — merged settings

```bash
CONFIG=$(bash "$DA/load-config.sh")
LABEL=$(echo "$CONFIG" | jq -r .label)
```

Merges built-in defaults ← `.docs-audit.json` (shared, committed) ←
`.docs-audit.local.json` (gitignored, per-developer), and prints the result as one
JSON object. Local wins. Arrays replace rather than concatenate.

Unlike deep and jira-workflow, invalid JSON or a non-object top-level value is
**fatal** here, not a fall-back-to-defaults: exit 1 with the offending file named
on stderr. This audit commits and opens issues, so running it under a config the
team did not actually write is worse than not running it.

(A *well-formed* config with a wrong-typed `extra_operational_paths` is a
different case, handled by `match-denylist.sh` below: it warns and falls back to
the base patterns rather than aborting.)

## `match-denylist.sh` — the operational gate

```bash
bash "$DA/match-denylist.sh" <repo-relative-path>
```

**The exit convention is inverted from the usual "0 means allowed":**

| exit | meaning |
| ---- | ------- |
| `0`  | path **is** operational — read-only, `fix_class="flag-only"` |
| `1`  | path is human-facing — eligible for `fix_class="auto"` |

Callers must fail closed: only exit 1 is a green light, and any other status —
including a crash — is treated as a denial. `iterate.sh apply-fixes` implements
exactly that, so a broken matcher can never turn into an unguarded write.

Patterns come from the base list in `operational-paths.md` plus
`extra_operational_paths` from config. **This script reads the two config files
directly rather than going through `load-config.sh`, on purpose:** it
union-merges the extras across shared and local, where `load-config.sh` replaces.
For a denylist, a local override must be able to add protection and never strip
it. A malformed `extra_operational_paths` warns on stderr and falls back to the
base patterns.

## `iterate.sh` — loop state

```bash
eval "$(bash "$DA/iterate.sh" start)"                                  # sets RUN_DIR, ITERATION
TOTAL=$(bash "$DA/iterate.sh" merge-findings "$RUN_DIR" "$ITERATION")
APPLIED=$(bash "$DA/iterate.sh" apply-fixes "$RUN_DIR" "$ITERATION")
bash "$DA/iterate.sh" summarize "$RUN_DIR" "$ITERATION" "$APPLIED"
STATUS=$(bash "$DA/iterate.sh" check-convergence "$RUN_DIR" "$ITERATION" "$MAX_ITER")
```

- **`start`** — prints `RUN_DIR=…` and `ITERATION=…` for `eval`. `RUN_DIR` is
  **absolute**: the caller evaluates it in a shell that has not moved to the repo
  root, and a relative value would put the sub-agents' findings under the caller's
  cwd while the scripts read them from the root. Creates the run directory on the
  first call of a run; on later calls reuses it and increments
  past the highest iteration that has a `summary.json`. A run whose `run-meta.json`
  is more than 24h old is archived rather than resumed, so a crashed run can't pin
  every future invocation to a stale directory.
- **`merge-findings`** — concatenates the per-category `.jsonl` files into
  `findings.jsonl` and prints the well-formed finding count. Uses `awk 1` rather
  than `cat` so a sub-agent's missing trailing newline can't fuse the last finding
  of one file to the first of the next.
- **`apply-fixes`** — applies every `auto` finding that survives the denylist gate,
  one commit per category, staging only the paths it actually wrote. Prints the
  applied count. Supports `append`, `create`, and `edit` (unified diff via
  `patch -p0`); an unknown operation is skipped, not guessed at.
- **`count-findings`** — the count alone, without rewriting anything.
- **`summarize`** — writes `iteration-<N>/summary.json` from the findings file.
  Counts JSON objects, not lines: a blank line or a stray line of sub-agent prose
  would inflate a `wc -l` count and keep `check-convergence` from ever seeing a
  zero-finding iteration. Rejects a non-numeric applied count.
- **`check-convergence`** — prints `DONE` (two consecutive iterations with zero
  findings and zero fixes), `TIMEOUT` (iteration ≥ max), or `CONTINUE`. Updates
  `converged_streak` in `run-meta.json` as a side effect, so calling it twice for
  one iteration corrupts the streak.

## `ensure-label.sh` / `create-issue-fallback.sh` — GitHub

```bash
bash "$DA/ensure-label.sh" "$LABEL"
bash "$DA/create-issue-fallback.sh" "$LABEL" "$TITLE" "$RUN_DIR/issue-body.md"
```

`ensure-label.sh` is idempotent and always uses `gh` — there is no MCP equivalent
for label creation. `create-issue-fallback.sh` is only for when the GitHub MCP
server is unavailable; prefer `mcp__github__issue_write` and fall back on a
tool-not-available error. It prints the issue URL on success.

## Path placeholders in `audit-prompt.md`

`audit-prompt.md` is a template containing `__DOCS_AUDIT_SCRIPTS__` and
`__DOCS_AUDIT_REFS__`. SKILL.md Step 5 substitutes both with absolute paths before
dispatch. Do not "fix" the placeholders to `${CLAUDE_PLUGIN_ROOT}/scripts`: in
ralph-loop mode the body is re-fed by a Stop hook outside the skill's context,
where neither that variable nor a plugin-relative path resolves.
