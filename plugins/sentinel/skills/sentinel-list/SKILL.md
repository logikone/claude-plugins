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

Present each entry's `name`, `purpose`, `scope`, and how long ago
`last_seen` was, in plain prose — not a raw JSON dump. Flag any entry whose
`last_seen` is more than ~35 minutes old as likely stale (its session ended
without deregistering; the heartbeat interval is 30 minutes).
