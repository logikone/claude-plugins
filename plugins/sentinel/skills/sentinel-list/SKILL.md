---
name: sentinel-list
description: >
  This skill should be used when the user asks "what sentinels are active",
  "who's watching for hand-offs", "list sentinels", or wants to see which
  sessions are registered to receive relayed issues.
version: 0.1.0
allowed-tools: ["Bash"]
---

# Sentinel List

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/registry.sh" list
```

Render the result as a markdown table with columns `Name` and `Purpose` —
not a raw JSON dump. Below the table, call out `scope` and how long ago
`last_seen` was for each entry in a short line per sentinel (scope doesn't
fit a table column without wrapping badly). Flag any entry whose
`last_seen` is more than ~35 minutes old as likely stale (its session ended
without deregistering; the heartbeat interval is 30 minutes).

If the registry is empty, say so plainly — don't render an empty table.
