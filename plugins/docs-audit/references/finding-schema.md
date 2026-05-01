# Finding Schema

Each detection sub-agent emits findings as line-delimited JSON (`.jsonl`). One JSON object per line.

## Fields

| Field | Type | Required | Description |
|---|---|---|---|
| `category` | string | yes | One of: `drift`, `coverage`, `consistency`, `style`, `plan_hygiene` |
| `severity` | string | yes | One of: `high`, `medium`, `low` |
| `files` | array of strings | yes | Repo-relative paths the finding concerns; first entry is primary |
| `description` | string | yes | Plain-English description of the issue |
| `recommendation` | string | yes | Specific suggested action; must include alternatives if ambiguous |
| `fix_class` | string | yes | One of: `auto`, `flag-only` |
| `auto_fix` | object | only if `fix_class=auto` | See below |

## `auto_fix` sub-object

| Field | Type | Description |
|---|---|---|
| `operation` | string | One of: `edit`, `append`, `create` |
| `path` | string | Target path (must be the same as `files[0]`) |
| `diff` | string | Unified diff for `edit`, content to append for `append`, full file body for `create` |

## Example findings

Drift, flag-only:

```json
{"category":"drift","severity":"medium","files":["plugins/jira-workflow/README.md"],"description":"README mentions a --dry-run flag at line 42 but jira-create/SKILL.md no longer documents it.","recommendation":"Either restore the flag in the skill or remove the README mention.","fix_class":"flag-only"}
```

Coverage, auto-fixable:

```json
{"category":"coverage","severity":"low","files":["plugins/jira-workflow/README.md"],"description":"Skill jira-routine is not mentioned in the plugin README's skill list.","recommendation":"Append a bullet to the skill list referencing jira-routine.","fix_class":"auto","auto_fix":{"operation":"append","path":"plugins/jira-workflow/README.md","diff":"- jira-routine — schedule recurring Jira agents\n"}}
```
