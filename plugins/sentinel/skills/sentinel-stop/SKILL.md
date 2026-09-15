---
name: sentinel-stop
description: >
  This skill should be used when the user wants this sentinel session to
  stop watching for and announcing itself to new sessions — "stop being a
  sentinel", "stop watching for sessions", "deregister the sentinel".
version: 0.1.0
allowed-tools: ["Bash", "Read", "TaskStop"]
---

# Sentinel Stop

> **Deferred tools.** `TaskStop` is deferred-only. Load its schema via
> `ToolSearch` before the first call (e.g.
> `ToolSearch({query: "select:TaskStop"})`). Otherwise the call fails with
> `InputValidationError`.

1. Read the sentinel id: `cat "$CLAUDE_JOB_DIR/tmp/sentinel_id"` (or wherever
   `sentinel-start` wrote it for this session).
2. Deregister: `bash "${CLAUDE_PLUGIN_ROOT}/scripts/registry.sh" deregister "$id"`.
3. `TaskStop` the running watch-sockets.sh Monitor task if you still have
   its task id in context; otherwise it will simply expire on its own
   30-minute timeout with no further effect once deregistered.
4. Confirm to the user that the sentinel is stopped and deregistered.
