# Helper Scripts

Three scripts hold the config, artifact, and run-state logic every skill needs. Call them
instead of reading `deep.json` or hand-editing a profile JSON — hand-rolled
merges drift, and updating one block of a profile is a read-modify-write that
is easy to get wrong.

All three need `Bash` in the skill's `allowed-tools`, and all three require `jq`.

## `deep-config.sh` — resolved settings

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/deep-config.sh"                        # merged config as JSON
bash "${CLAUDE_PLUGIN_ROOT}/scripts/deep-config.sh" get output_dir         # one value
bash "${CLAUDE_PLUGIN_ROOT}/scripts/deep-config.sh" output-dir             # absolute output path
bash "${CLAUDE_PLUGIN_ROOT}/scripts/deep-config.sh" resolve-depth "$FLAG"  # flag > config > standard
bash "${CLAUDE_PLUGIN_ROOT}/scripts/deep-config.sh" resolve-live "$FLAG"   # flag > config > false
```

Full merge of `deep.json` (shared, committed) and `deep.local.json`
(gitignored, per-developer); local wins. Both are resolved from the project
root, not the caller's working directory, so a skill invoked from a
subdirectory sees the same settings as one invoked from the root.

`resolve-depth` and `resolve-live` take the command-line flag value and fall
back to config, then to the built-in default. Pass an empty string when no
flag was given. They are the rejection guard as well as the lookup:
`resolve-depth shallow` exits 2 rather than silently generating at the wrong
depth.

`get` prints array values one per line and exits 1 if the key has no value.
A falsy value like `live_search_default: false` is a value, not a miss.

A missing or corrupt config file reads as "use the defaults", never as an
error — a broken `deep.local.json` cannot stop a research run.

## `deep-artifact.sh` — slugs, paths, and artifact writes

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/deep-artifact.sh" slug "Cardiothoracic Surgeon"
bash "${CLAUDE_PLUGIN_ROOT}/scripts/deep-artifact.sh" path profile cardiothoracic-surgeon
bash "${CLAUDE_PLUGIN_ROOT}/scripts/deep-artifact.sh" check "$PROFILE"
bash "${CLAUDE_PLUGIN_ROOT}/scripts/deep-artifact.sh" init "$PROFILE" "Cardiothoracic Surgeon" cardiothoracic-surgeon true
bash "${CLAUDE_PLUGIN_ROOT}/scripts/deep-artifact.sh" put-block "$PROFILE" persona '{"archetype":"..."}'
bash "${CLAUDE_PLUGIN_ROOT}/scripts/deep-artifact.sh" put-task "$PROFILE" "patient handoff" '["step","step"]'
bash "${CLAUDE_PLUGIN_ROOT}/scripts/deep-artifact.sh" merge "$PROFILE" "$FOUNDATION_JSON"
bash "${CLAUDE_PLUGIN_ROOT}/scripts/deep-artifact.sh" write "$REPORT" "$REPORT_JSON"
```

Every subcommand that touches an artifact takes a **file path**, not a slug.
`--from <profile.json>` can point anywhere on disk, and a slug would resolve
the wrong file. `path` is the only slug-to-path conversion:

| kind         | resolves to                          |
| ------------ | ------------------------------------ |
| `profile`    | `<output_dir>/<slug>.json`           |
| `persona`    | `<output_dir>/<slug>-persona.md`     |
| `blueprint`  | `<output_dir>/<slug>-blueprint.md`   |
| `checklists` | `<output_dir>/<slug>-checklists.md`  |
| `report`     | `<output_dir>/research/<slug>.json`  |
| `report-md`  | `<output_dir>/research/<slug>.md`    |

`component-path` is the same idea for a *generated component* rather than a
research artifact:

```bash
bash "$DA" component-path plugin agent software-architect deep
bash "$DA" component-path project skill software-architect
bash "$DA" component-path user reference software-architect
bash "$DA" component-path path agent software-architect docs/research
```

| kind | base | agent | skill | reference |
| --- | --- | --- | --- | --- |
| `plugin` | `plugins/<name>/` | `agents/<slug>.md` | `skills/<slug>/SKILL.md` | `references/<slug>.md` |
| `project` | `.claude/` | `agents/<slug>.md` | `skills/<slug>/SKILL.md` | `references/<slug>.md` |
| `user` | `~/.claude/` | `agents/<slug>.md` | `skills/<slug>/SKILL.md` | `references/<slug>.md` |
| `path` | the given directory | `<slug>.md` | `<slug>/SKILL.md` | `<slug>.md` |
| `none` | — | exit 2 | exit 2 | exit 2 |

Paths are absolute. `kind: none` is `deep-generate`'s "display only" option and
has no path by definition, so asking for one is a usage error. A `reference`
document is inert wherever it lands — nothing loads a `references/` directory
automatically; a skill or agent has to point at it.

- **`check`** — exit 0 prints the artifact's `generated_at`; exit 1 is a miss
  with empty stdout. A missing or corrupt file is a miss, not an error.
  `check` never writes, so it is safe on the cached-artifact prompt.
- **`init`** — writes a minimal artifact (`profession`, `slug`,
  `generated_at`, `live_search_used`) and creates the output directory. Exits
  1 if the file already exists, so it can never clobber a profile.
- **`put-block`** — replaces one top-level block and preserves every sibling.
  Use it for `persona`, `blueprint`, and `checklists`. Exits 1 if the artifact
  does not exist yet — call `init` first.
- **`put-task`** — merges one entry into `checklists.common_tasks` without
  touching `daily_excellence` or the other tasks. This is the `--task` path.
  On a profile that has no `checklists` block yet, it seeds
  `daily_excellence` as an empty array so downstream readers can rely on the
  key existing.
- **`merge`** — overwrites the given top-level keys and leaves every other key
  alone. Use it to refresh a profile's foundational fields without disturbing
  `persona`, `blueprint`, or `checklists`.
- **`write`** — replaces the whole artifact. Use it for a full report or a
  full profile built in one pass, not for a single block.

Every write is atomic (`mktemp` + `mv`) and refreshes `generated_at`. Exit 2
is a usage or validation error — a malformed JSON argument or a bad argument
count, not a miss.

Companion markdown is model output, not a script concern: generate it and
write it with the `Write` tool, using the section structure in
`output-formats.md`.

## `deep-workflow.sh` — run manifests

```bash
bash "$DW" path software-architect
bash "$DW" init software-architect "$MANIFEST_JSON"
bash "$DW" read software-architect
bash "$DW" list
bash "$DW" add software-architect "$ARTIFACT_JSON"
bash "$DW" mark software-architect a1 done "$PROFILE"
bash "$DW" next software-architect
bash "$DW" done software-architect
bash "$DW" paths software-architect
bash "$DW" complete software-architect
bash "$DW" complete software-architect "$COMPONENT_PATH"
```

One manifest per run, at `<output_dir>/.deep-workflow/<slug>.json`. It records
the run's subject, classification, goal, resolved settings, and every planned
research artifact with a status.

- **`path`** — prints the manifest path for a slug. It does not read or
  create the file, so it has no failure mode; call it rather than assembling
  the path.
- **`init`** — writes a new run. Exits **3** when that slug's run is still
  `in_progress`; that is the one case where overwriting loses work, and it is
  what makes resume explicit. A `complete` predecessor is archived to
  `<slug>.<created_at>.json` (punctuation stripped) and `init` returns 0, so
  `<slug>.json` is always the current run and history is kept.
- **`read`** — prints the manifest as JSON. Exits **1** when no run exists
  for that slug, or when its JSON does not parse: a corrupt manifest is a
  miss, since there is nothing safe to resume from either way. That `exit 1`
  inside `$(...)` only sets `$?`, so every caller writes
  `manifest=$(... read ...) || exit 1`.
- **`add`** — appends an artifact, assigns the next `aN` id, and prints it.
  Validates the shape: `kind` must be `profession` or `report`, `subject` and
  `slug` must be non-empty, and `status` — which defaults to `pending`, as
  `path` defaults to `null` — must be a known one. `init` applies the same rules
  to every entry in `artifacts[]`, before it archives anything. A manifest is
  hand-editable, and an artifact with no slug reaches the workflow's pre-gate as
  a request to research nothing.
- **`mark`** — sets an artifact's status, path, and note. Exits 2 on an unknown
  id rather than silently doing nothing. Paths are normalized to repo-relative:
  both producers print absolute paths, and a manifest is a committable file.
- **`next`** — the research loop's iterator: the first `pending` artifact as
  JSON, exit **1** when none are left.
- **`done`** — every `done` artifact as a JSON array, with each `path`
  absolutized against the project root. The manifest stores paths
  repo-relative so it stays committable; consumers need to open the file, so
  the conversion lives in one place. `deep-generate --from-manifest` reads the
  run through this, never by filtering `.artifacts` itself.
- **`paths`** — derived from `done`: the absolute path of every `done`
  artifact, one per line.
- **`list`** — one line per `in_progress` run, `<slug>\t<subject>\t<done>/<total>`.
  Archives never appear.
- **`complete`** — sets the run `status`. Given a second argument, records it as
  the run's `component`, relativized: that is the path `deep-generate` reported
  on its `COMPONENT:` line, and recording it is what makes the kept manifest a
  full record of the run rather than just its research.

| Code | Meaning |
| --- | --- |
| 0 | success |
| 1 | manifest not found, or `next` found no pending artifact |
| 2 | bad arguments, invalid JSON, unknown subcommand |
| 3 | `init` against a run that is still `in_progress` |

Every write is atomic (`mktemp` + `mv`). Requires `jq`.
