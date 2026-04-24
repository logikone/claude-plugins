# Jira Workflow Plugin — Configuration

Configuration uses two JSON files at your **project root** (the directory
where you run Claude Code):

| File | Purpose | Committed? |
|------|---------|------------|
| `.jira-workflow.json` | Shared project settings | Yes |
| `.jira-workflow.local.json` | Per-developer overrides | No (gitignored) |

Local values always win over shared values.

---

## Quick Start

1. Copy `jira-workflow.example.json` to your project root as `.jira-workflow.json`
2. Set `jira_project` to your Jira project key (e.g. `"MYPROJ"`)
3. Optionally copy `jira-workflow.local.example.json` as `.jira-workflow.local.json`
   and set your `user_prefix`

---

## Shared Config (`.jira-workflow.json`)

```json
{
  "jira_project": "MYPROJ",
  "agile_stance": "pragmatic",
  "points_scale": "tshirt",
  "sprint_auto_add": false,
  "branch_excludes": [
    "main",
    "master",
    "develop",
    "release/*",
    "hotfix/*"
  ]
}
```

### Options

| Key | Required | Default | Description |
|-----|----------|---------|-------------|
| `jira_project` | Yes | — | Jira project key (e.g. `MYPROJ`, `ACME`) |
| `agile_stance` | No | `pragmatic` | Quality gate behavior (see below) |
| `points_scale` | No | `tshirt` | Story point scale (`tshirt`, `fibonacci`, `linear`, `none`) |
| `sprint_auto_add` | No | `false` | Silently add issues to active sprint on `jira-start` |
| `branch_excludes` | No | `["main","master"]` | Branch names/globs that skip all hook checks |

### `branch_excludes`

Branches matching any of these patterns are ignored by all hooks
(commit trailer check, branch detector, context monitor). Standard
glob syntax: `*` matches any characters, `?` matches one character.

```json
"branch_excludes": ["main", "master", "develop", "release/*", "chore/*"]
```

### `agile_stance`

| Value | Behavior |
|-------|---------|
| `textbook` | Enforces DoR, DoD, INVEST; blocks on gaps |
| `pragmatic` | Surfaces gaps as warnings; never blocks (default) |
| `structural` | Enforces issue format only; relaxed about process |

---

## Local Config (`.jira-workflow.local.json`)

Per-developer overrides. Add `.jira-workflow.local.json` to your project's
`.gitignore` so it is never committed.

```json
{
  "user_prefix": "jsmith",
  "agile_stance": "structural"
}
```

### Options

| Key | Description |
|-----|-------------|
| `user_prefix` | Your username prefix for branch names (e.g. `jsmith` → `jsmith/PROJ-123-desc`) |
| Any shared key | Overrides the shared `.jira-workflow.json` value |
