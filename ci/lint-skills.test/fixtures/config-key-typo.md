---
name: config-key-typo
description: Use when checking that config-key typos are flagged.
---

# Config Key Typo

Reads `branch_exclude` from the config — the canonical key is
`branch_excludes` (plural). This is the kind of typo the linter must catch
because nothing else will.
