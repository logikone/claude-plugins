---
name: sentinel-stop
description: >
  This skill should be used when the user wants this sentinel session to
  stop watching for and announcing itself to new sessions — "stop being a
  sentinel", "stop watching for sessions", "deregister the sentinel".
version: 0.2.0
allowed-tools: ["Bash", "Read", "TaskStop", "SendMessage"]
---

# Sentinel Stop

> **Deferred tools.** `TaskStop` and `SendMessage` are deferred-only. Load
> their schemas via `ToolSearch` before the first call (e.g.
> `ToolSearch({query: "select:TaskStop,SendMessage"})`). Otherwise the call
> fails with `InputValidationError`.

1. Read the sentinel id: `cat "$CLAUDE_JOB_DIR/tmp/sentinel_id"` (or wherever
   `sentinel-start` wrote it for this session). Read the known-sessions file
   path the same way (or fall back to `$CLAUDE_JOB_DIR/tmp/sentinel_known.json`,
   the path `sentinel-start` conventionally uses).
2. Announce the shutdown to every session already onboarded, before
   deregistering — `registry.sh get` still needs to resolve after this
   point, so the order matters:

   ```bash
   targets=$(bash "${CLAUDE_PLUGIN_ROOT}/scripts/reannounce-targets.sh" "$known_file")
   outro=$(bash "${CLAUDE_PLUGIN_ROOT}/scripts/compose-outro.sh" "$id")
   ```

   For each entry in `targets`, `SendMessage` its `name` field with `$outro`.
   A session that has since ended is unreachable — that failure is expected
   and not an error to fix.
3. Deregister: `bash "${CLAUDE_PLUGIN_ROOT}/scripts/registry.sh" deregister "$id"`.
4. `TaskStop` the running watch-real-sessions.sh Monitor task if you still
   have its task id in context; otherwise it will expire on its own
   30-minute timeout with no further effect once deregistered.
5. Confirm to the user that the sentinel is stopped, deregistered, and that
   onboarded sessions were notified.
