# codex-watch

Get a notification when a background Codex job finishes. The monitor starts with each interactive Claude Code session and checks its jobs every 15 seconds.
The first poll reports running jobs and silently records jobs that have already finished.

Install the monitor:

```
/plugin marketplace add logikone/claude-plugins
/plugin install codex-watch@logikone
```


Enable the Codex plugin `codex@openai-codex`. The monitor needs Bash, jq, Perl, and Node.js.
If the Codex plugin is missing or disabled, or its companion is missing, the monitor exits silently.

## Notifications

Each line produces one notification. Job summaries fit on one line and contain at most 80 characters.

```text
CODEX WATCH: polling every <n>s, <scope>
CODEX RUNNING: <id> <kind> <write|read-only> "<summary>"
CODEX DONE: <id> in <time> "<summary>" — /codex:result <id>
CODEX FAILED: <id> (<status>) in <time> "<summary>" — /codex:result <id>
CODEX STALLED: <id> no update for <n> min (phase: <phase>)
CODEX WATCHER DEGRADED: 5 consecutive status failures
CODEX WATCHER RECOVERED: status reachable again
CODEX WATCHER SKIPPED: already running (pid <pid>)
CODEX WATCHER FAILED: <reason>
```

The monitor reports a stall once per job after 10 minutes without an update.
Use `/codex:result <id>` to read the full result.

## Files

- `monitors/monitors.json` registers `scripts/watch-codex.sh` as the session monitor.
- The monitor stores `seen.tsv` and `stalled` in a session directory under `CLAUDE_PLUGIN_DATA`. The default data directory is `~/.claude/codex-watch`.
- `status.json` holds the current companion reply during a poll.
- `scripts/take-lock.pl` checks the PID before it reuses a lock. The PID file sits beside the data directory so it survives a data reset.

## Tests

```
bash plugins/codex-watch/scripts/tests/watch-codex-test.sh
```

The tests use a local companion fixture, so they need no Codex account. `ci/validate-plugins.sh` runs them in CI.

## Disable the monitor

Disable `codex-watch` in `/plugin`. An active monitor runs until the session ends.
The plugin uses experimental monitors. They run outside the sandbox with your permissions and start only in interactive sessions. [Claude Code monitor documentation](https://code.claude.com/docs/en/plugins/components#monitors)
