# docs-audit Configuration

Place these files in the *consuming* repo's root (the repo where you run docs-audit), not inside the plugin directory.

## `.docs-audit.json` (committed; team-wide)

Shared, version-controlled configuration.

| Field | Type | Default | Description |
|---|---|---|---|
| `label` | string | `"doc-audit"` | GitHub issue label name (created on first run if missing) |
| `loop_mode` | string | `"auto"` | One of `"auto"`, `"ralph-loop"`, `"inline"`. `"auto"` detects ralph-loop and prefers it; `"ralph-loop"` requires it; `"inline"` skips detection |
| `max_iterations` | integer | `10` | Hard cap on convergence iterations |
| `extra_audit_paths` | array of strings | `[]` | Repo-relative paths added to the auto-fix scope (e.g., `["plans/", "docs/"]`) |
| `extra_operational_paths` | array of strings | `[]` | Repo-relative glob patterns added to the read-only denylist |
| `custom_linter` | string \| null | `null` | Optional path to a linter script invoked by the style sub-agent |

## `.docs-audit.local.json` (gitignored; per-developer)

Same schema as the shared file. Any field overrides the shared file. Common uses:
- Force `inline` mode locally for faster iteration
- Reduce `max_iterations` while debugging

## Validation

Both files must be JSON objects. Invalid JSON, or a top-level value that is not an
object, is a hard error that stops the audit rather than a silent fall back to
defaults: the audit writes commits and opens issues, so it should never run under
a config the team did not actually write.

Both are resolved from the repo root, so it does not matter which directory you
start the audit from.

## Repo example

For this marketplace, the shared file would be:

```json
{
  "extra_audit_paths": ["plans/", "plans-workspace/", "ci/"],
  "custom_linter": "ci/lint-skills.sh"
}
```

All other fields take defaults.

## Gitignore

Ensure `.docs-audit.local.json` and the `.docs-audit/` state directory are gitignored:

```
.docs-audit.local.json
.docs-audit/
```

The skill adds these patterns automatically on first run if they are absent.
