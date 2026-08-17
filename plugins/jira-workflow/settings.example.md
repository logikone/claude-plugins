# Jira Workflow Plugin — Configuration

Configuration uses two JSON files at your **project root** (the directory
where you run Claude Code):

| File                        | Purpose                 | Committed?      |
| --------------------------- | ----------------------- | --------------- |
| `.jira-workflow.json`       | Shared project settings | Yes             |
| `.jira-workflow.local.json` | Per-developer overrides | No (gitignored) |

**Skills** (slash commands) perform a full merge: local values always win
over shared values. **Hooks** (background scripts) read only `user_prefix`
and `branch_excludes` from the local file. Project-wide settings are locked
to the shared file so team-wide quality gates stay consistent regardless of
individual developer preferences.

---

## Quick Start

1. Copy `jira-workflow.example.json` to your project root as `.jira-workflow.json`.
2. Set `jira_project` to your Jira project key (e.g. `"MYPROJ"`).
3. Optionally copy `jira-workflow.local.example.json` as
   `.jira-workflow.local.json` and set your `user_prefix`.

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
  ],
  "github_repo": "https://github.com/org/repo"
}
```

### Options

| Key               | Required | Default             | Description                                                          |
| ----------------- | -------- | ------------------- | -------------------------------------------------------------------- |
| `jira_project`    | Yes      | —                   | Jira project key (e.g. `MYPROJ`, `ACME`)                             |
| `agile_stance`    | No       | `pragmatic`         | Quality gate behavior (see below)                                    |
| `points_scale`    | No       | `tshirt`            | Story point scale (`tshirt`, `fibonacci`, `linear`, `none`)          |
| `sprint_auto_add` | No       | `false`             | Silently add issues to active sprint on `jira-start`                 |
| `branch_excludes` | No       | `["main","master"]` | Branch names/globs that skip all hook checks                         |
| `github_repo`     | No       | —                   | GitHub repository URL; used by `jira-routine` for remote git context |

### `branch_excludes`

Branches matching any of these patterns are ignored by all hooks (commit
trailer check, branch detector, context monitor). Use standard glob
syntax: `*` matches any characters, `?` matches one character.

```json
"branch_excludes": ["main", "master", "develop", "release/*", "chore/*"]
```

### `agile_stance`

| Value        | Behavior                                             |
| ------------ | ---------------------------------------------------- |
| `textbook`   | Enforces DoR, DoD, INVEST. Blocks on gaps.           |
| `pragmatic`  | Surfaces gaps as warnings. Never blocks. *(default)* |
| `structural` | Enforces issue format only. Relaxed about process.   |

---

## Local Config (`.jira-workflow.local.json`)

Per-developer settings. Add `.jira-workflow.local.json` to your project's
`.gitignore` so it is never committed.

```json
{
  "user_prefix": "jsmith",
  "branch_excludes": ["scratch/*", "personal/*"],
  "agile_stance": "textbook"
}
```

### Options

| Key               | Description                                                                    |
| ----------------- | ------------------------------------------------------------------------------ |
| `user_prefix`     | Your username prefix for branch names (e.g. `jsmith` → `jsmith/PROJ-123-desc`) |
| `branch_excludes` | Additional branches to skip. Merged with, not replacing, the project list      |
| `agile_stance`    | Personal override for quality gate behavior (skills only — see note below)     |
| `points_scale`    | Personal override for story point scale (skills only — see note below)         |
| `sprint_auto_add` | Personal override for sprint auto-add behavior (skills only — see note below)  |

> **Hook vs. skill behavior:** Background hooks (`commit-validator`,
> `branch-detector`, `context-monitor`) read only `user_prefix` and
> `branch_excludes` from the local file. When hooks run, project-wide
> settings (`agile_stance`, `points_scale`, `sprint_auto_add`) always come
> from the shared file, keeping team quality gates consistent. Slash-command
> skills perform a full merge, so local overrides of any key take effect
> when you run `/jira-workflow:jira-start` and similar commands.
