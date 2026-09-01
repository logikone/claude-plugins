# Helper Scripts

Two scripts hold the config and artifact logic every skill needs. Call them
instead of reading `deep.json` or hand-editing a profile JSON — hand-rolled
merges drift, and updating one block of a profile is a read-modify-write that
is easy to get wrong.

Both need `Bash` in the skill's `allowed-tools`, and both require `jq`.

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
