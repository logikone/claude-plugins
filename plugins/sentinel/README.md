# sentinel

Turn a Claude Code session into a named watcher for other Claude Code sessions on the same machine.
A sentinel announces its purpose and hand-off scope to each new session. A session that hits work in
that scope relays it to the sentinel instead of solving it out of scope.

## How it works

- A **sentinel** is a session that registers a purpose and a scope in a machine-wide registry.
- The purpose says what the sentinel does. The scope says what other sessions must hand off to it.
- The sentinel sends its announcement to every session that already runs, then watches for new ones.
- Two paths deliver the announcement. The push path is a `SendMessage` from the sentinel. The pull
  path is a `SessionStart` hook that reads the registry directly. The pull path covers a push that
  was missed, denied, or sent before the new session was ready.
- A sentinel acts only while its own conversation is live. It is not an operating-system daemon.

## Installation

```
/plugin marketplace add logikone/claude-plugins
/plugin install sentinel@logikone
```

Requirements:

- Claude Code with the `claude agents --json` command.
- `bash`, `jq`, and `uuidgen` on `PATH`.
- The `Monitor`, `ListAgents`, and `SendMessage` tools. The skills load `AskUserQuestion`, `TaskStop`,
  and `SendMessage` through `ToolSearch` when the host defers them.

## Skills

| Skill                      | Purpose                                                                 |
| -------------------------- | ----------------------------------------------------------------------- |
| `/sentinel:sentinel-start` | Register this session as a sentinel, announce it, and arm the watcher   |
| `/sentinel:sentinel-list`  | List the active sentinels, with scope and the age of each heartbeat     |
| `/sentinel:sentinel-stop`  | Tell onboarded sessions, deregister, and stop the watcher               |

### Start a sentinel

```
/sentinel:sentinel-start Fix bugs in the billing plugins -- scope: the billing repo, plugin code only
```

Text before ` -- ` is the purpose. Text after it is the scope. With no argument, the skill infers 2 or
3 candidate purposes from the conversation, the repository, and the branch. It then asks you to pick
one. It never registers a guessed purpose without your confirmation, because the text goes to other
sessions.

The skill runs these steps:

1. **Resume check.** It looks up the short name in the registry. If an entry exists, it offers to
   resume that sentinel with its saved purpose, scope, and id, or to start fresh under a new name.
2. **Register.** It writes the entry to the registry and saves the id under `$CLAUDE_JOB_DIR/tmp`.
3. **Announce.** `sentinel-cycle.sh` lists every other session. The skill sends the announcement to
   each real one.
4. **Watch.** `Monitor` runs `watch-real-sessions.sh` for 30 minutes at a time. Each output line is
   one new real session.
5. **Reconcile.** When the watch expires, the skill runs `sentinel-cycle.sh` once, which also sends a
   heartbeat, and then re-arms the watch.

Arm the watch once. A second `Monitor` call on a live watch starts a second loop, and the lock in
`watch-real-sessions.sh` makes that call exit at once. If the host restarts and kills the watch, the
skill re-arms it in the same turn.

### List sentinels

`/sentinel:sentinel-list` prints a table of `Name` and `Purpose`, and one line for each sentinel with
its scope and `last_seen`. It marks an entry as probably stale when the last heartbeat is older than
about 35 minutes. The heartbeat interval is 30 minutes.

### Stop a sentinel

`/sentinel:sentinel-stop` sends a shutdown notice to every onboarded session, removes the registry
entry, and stops the watch. The notice goes out first, because the notice text reads the registry
entry. A session that has ended cannot receive the notice. That failure is expected.

## Refine a sentinel

A peer can send a scope or purpose change as a plain message. The sentinel applies it with
`registry.sh update`. When the output has `"reannounce": true`, the sentinel sends the refreshed
announcement to every onboarded session. Use `reannounce-targets.sh` to get that list.

## The registry

The registry is one JSON array at `~/.claude/sentinels/registry.json`. It is machine-wide, not
per-project. Only `scripts/registry.sh` writes it.

| Field         | Meaning                                              |
| ------------- | ---------------------------------------------------- |
| `id`          | A lowercase UUID                                     |
| `name`        | The short name, such as `plugins` or `dotclaude`     |
| `purpose`     | What the sentinel does                               |
| `scope`       | What other sessions must hand off to it              |
| `session_ref` | The address that `SendMessage` uses for the session  |
| `started_at`  | When the sentinel registered, in UTC                 |
| `last_seen`   | The last heartbeat, in UTC                           |

Writes use a lock directory, because `flock` does not exist on macOS. The uutils `mkdir` of Ubuntu 26.04 can exit 0 for
two racing calls. So the writer that creates the `pid` file in that directory with `O_EXCL` holds the lock. A write reclaims the lock of a dead writer.

`registry.sh` commands:

| Command                              | Action                                                                             |
| ------------------------------------ | ---------------------------------------------------------------------------------- |
| `register <id> <name> <purpose> <scope> <session-ref>` | Add an entry                                                     |
| `deregister <id>`                    | Remove an entry                                                                    |
| `touch <id>`                         | Set `last_seen` to now                                                             |
| `update <id> [--name\|--purpose\|--scope\|--session-ref]` | Patch fields. Prints `entry`, `changed_fields`, and `reannounce` |
| `list`                               | Print the whole array                                                              |
| `get <id>`                           | Print one entry, or nothing                                                        |
| `get-by-name <name>`                 | Print one entry by name, so a new session can resume it                            |

## Session discovery and filtering

Sentinel finds sessions with `claude agents --json`, not with the `ListAgents` text. The JSON gives a
stable `sessionId` and a `cwd` for each session. A mid-session rename does not break a lookup by
`sessionId`.

Ephemeral sessions never get an announcement. `skip-session.sh` checks the `cwd` first. A session
under `~/.claude-mem/observer-sessions/<n>` is claude-mem housekeeping, whatever its name shows. When
the `cwd` has no match, the script falls back to the name patterns of `skip-pattern.sh`.

The watcher filters before an event exists. `watch-real-sessions.sh` polls the session list every 3
seconds and prints one JSON line for each real new session. The calling model never spends a turn to
discard an ephemeral one. A session that is slow to register shows up on a later poll, and the
watcher never drops it.

## Environment variables

| Variable                   | Default                                    | Effect                                                         |
| -------------------------- | ------------------------------------------ | -------------------------------------------------------------- |
| `SENTINEL_REGISTRY_DIR`    | `~/.claude/sentinels`                      | Directory of the registry                                      |
| `SENTINEL_REGISTRY`        | `$SENTINEL_REGISTRY_DIR/registry.json`     | Path of the registry file                                      |
| `SENTINEL_POLL_INTERVAL`   | `3`                                        | Seconds between polls of the watcher                           |
| `SENTINEL_SKIP_PATTERNS`   | `^observer-sessions-[0-9a-f]+$` and `^[0-9]{4}-[0-9a-z]{2}$` | Newline-separated extended regexes for names to skip |

## Hooks

`hooks/hooks.json` registers one `SessionStart` hook, for the `startup`, `clear`, and `compact`
sources. `session-start-announce.sh` reads the registry and adds the list of active sentinels to the
new session as context. It prints nothing when the registry is missing or empty, or when `jq` is
missing. Each line shows the name, purpose, scope, the minutes since `last_seen`, and the address to
use with `SendMessage`.

## Scripts

All scripts live in `scripts/`.

| Script                  | Purpose                                                                              |
| ----------------------- | ------------------------------------------------------------------------------------ |
| `registry.sh`           | Read and write the registry                                                          |
| `list-sessions.sh`      | Print the sessions as JSON, without the current session                              |
| `skip-session.sh`       | Decide from one session object whether it is ephemeral                               |
| `skip-pattern.sh`       | Decide from a name whether it is ephemeral                                           |
| `sentinel-cycle.sh`     | One cycle: list, diff against the known file, classify, save the baseline, heartbeat |
| `watch-real-sessions.sh`| Poll for real new sessions until killed. Holds a `mkdir` lock on the known file      |
| `reannounce-targets.sh` | List the real sessions that still run, for a re-announcement                         |
| `compose-intro.sh`      | Render the announcement text from a registry entry                                   |
| `compose-outro.sh`      | Render the shutdown notice from a registry entry                                     |

The known-sessions file is a JSON array of `sessionId` strings. Scripts only add to it, so a resumed
session that drops out of the listing for one poll does not get announced twice.

## Tests

```
bash plugins/sentinel/scripts/tests/registry-test.sh
bash plugins/sentinel/scripts/tests/skip-pattern-test.sh
bash plugins/sentinel/scripts/tests/skip-session-test.sh
bash plugins/sentinel/scripts/tests/reannounce-targets-test.sh
bash plugins/sentinel/scripts/tests/watch-real-sessions-test.sh
```

`ci/validate-plugins.sh` runs every `scripts/tests/*-test.sh` file in CI.
