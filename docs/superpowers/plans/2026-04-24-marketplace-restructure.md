# Marketplace Restructure Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers-extended-cc:subagent-driven-development (recommended) or superpowers-extended-cc:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Restructure the `jira-workflow` repo into a `claude-plugins` marketplace that can host multiple independently installable Claude Code plugins.

**Architecture:** The repo root becomes the marketplace container with a single `marketplace.json` index and a `README.md`. All `jira-workflow` plugin content moves into `plugins/jira-workflow/` via `git mv` to preserve history. The `.claude-plugin/marketplace.json` file is promoted to the repo root and updated; the `.claude-plugin/plugin.json` stays with the plugin.

**Tech Stack:** bash, git

---

### Task 1: Move the repo directory on disk

**Goal:** Relocate the repo from `~/Source/jira-workflow` to `~/Source-Personal/claude-plugins` and verify git is intact.

**Files:**
- Move: `~/Source/jira-workflow` → `~/Source-Personal/claude-plugins`

**Acceptance Criteria:**
- [ ] Directory exists at `~/Source-Personal/claude-plugins`
- [ ] `git status` inside new path shows a clean working tree
- [ ] `git log --oneline -3` shows the expected recent commits

**Verify:** `git -C ~/Source-Personal/claude-plugins log --oneline -3` → shows 3 recent commits with correct author `logikone <4296009+logikone@users.noreply.github.com>`

**Steps:**

- [ ] **Step 1: Create the destination parent directory**

```bash
mkdir -p ~/Source-Personal
```

- [ ] **Step 2: Move the repo**

```bash
mv ~/Source/jira-workflow ~/Source-Personal/claude-plugins
```

- [ ] **Step 3: Verify git is intact**

```bash
git -C ~/Source-Personal/claude-plugins status
```
Expected: `On branch main — nothing to commit, working tree clean`

```bash
git -C ~/Source-Personal/claude-plugins log --oneline -3
```
Expected: 3 recent commits, all authored by `logikone <4296009+logikone@users.noreply.github.com>`

- [ ] **Step 4: Update your shell session**

```bash
cd ~/Source-Personal/claude-plugins
```

All subsequent steps assume this working directory.

---

### Task 2: Restructure plugin content into `plugins/jira-workflow/`

**Goal:** Move all `jira-workflow` plugin content from the repo root into `plugins/jira-workflow/` using `git mv` to preserve file history.

**Files:**
- Create dir: `plugins/jira-workflow/`
- Move: `agents/` → `plugins/jira-workflow/agents/`
- Move: `hooks/` → `plugins/jira-workflow/hooks/`
- Move: `skills/` → `plugins/jira-workflow/skills/`
- Move: `references/` → `plugins/jira-workflow/references/`
- Move: `jira-workflow.example.json` → `plugins/jira-workflow/jira-workflow.example.json`
- Move: `jira-workflow.local.example.json` → `plugins/jira-workflow/jira-workflow.local.example.json`
- Move: `settings.example.md` → `plugins/jira-workflow/settings.example.md`
- Extract: `.claude-plugin/marketplace.json` → `marketplace.json` (root)
- Move: `.claude-plugin/` → `plugins/jira-workflow/.claude-plugin/`
- Stay at root: `.gitignore`, `docs/`, `marketplace.json` (updated in Task 3), `README.md`

**Acceptance Criteria:**
- [ ] `plugins/jira-workflow/` contains all plugin components
- [ ] `plugins/jira-workflow/.claude-plugin/plugin.json` exists
- [ ] `marketplace.json` exists at repo root (moved from `.claude-plugin/marketplace.json`)
- [ ] `git log --follow -- plugins/jira-workflow/skills/jira-start/SKILL.md` shows full history
- [ ] `git status` shows only renames (no unexpected deletes or untracked files)

**Verify:** `git diff --stat HEAD` → all changes are renames, no content modifications

**Steps:**

- [ ] **Step 1: Create the plugin directory**

```bash
mkdir -p plugins/jira-workflow
```

- [ ] **Step 2: Promote marketplace.json to repo root before moving `.claude-plugin/`**

```bash
git mv .claude-plugin/marketplace.json marketplace.json
```

- [ ] **Step 3: Move `.claude-plugin/` into the plugin directory**

```bash
git mv .claude-plugin plugins/jira-workflow/.claude-plugin
```

- [ ] **Step 4: Move plugin component directories**

```bash
git mv agents    plugins/jira-workflow/agents
git mv hooks     plugins/jira-workflow/hooks
git mv skills    plugins/jira-workflow/skills
git mv references plugins/jira-workflow/references
```

- [ ] **Step 5: Move loose plugin files**

```bash
git mv jira-workflow.example.json       plugins/jira-workflow/jira-workflow.example.json
git mv jira-workflow.local.example.json plugins/jira-workflow/jira-workflow.local.example.json
git mv settings.example.md              plugins/jira-workflow/settings.example.md
```

- [ ] **Step 6: Verify status — only renames, nothing else**

```bash
git status
```
Expected: All lines show `renamed:` — no untracked files, no deletions.

```bash
git log --follow --oneline -3 -- plugins/jira-workflow/skills/jira-start/SKILL.md
```
Expected: Shows 3 commits — history is preserved through the rename.

- [ ] **Step 7: Commit**

```bash
git add -A
git commit -m "refactor: move jira-workflow plugin into plugins/ subdirectory"
```

---

### Task 3: Update root `marketplace.json` and write root `README.md`

**Goal:** Update the root marketplace index to point to the new plugin path, rename the marketplace, and add a root README explaining the repo structure and install instructions.

**Files:**
- Modify: `marketplace.json`
- Create: `README.md`

**Acceptance Criteria:**
- [ ] `marketplace.json` has `name: "claude-plugins"` and `source: "./plugins/jira-workflow"`
- [ ] `README.md` exists at root with install instructions for both marketplace and individual plugin
- [ ] `cat marketplace.json | jq .plugins[0].source` outputs `"./plugins/jira-workflow"`

**Verify:** `cat marketplace.json | jq '{name, source: .plugins[0].source}'` → `{"name": "claude-plugins", "source": "./plugins/jira-workflow"}`

**Steps:**

- [ ] **Step 1: Update `marketplace.json`**

Replace the full contents of `marketplace.json` with:

```json
{
  "name": "claude-plugins",
  "owner": {
    "name": "logikone",
    "email": "4296009+logikone@users.noreply.github.com"
  },
  "plugins": [
    {
      "name": "jira-workflow",
      "source": "./plugins/jira-workflow",
      "description": "Full Jira lifecycle management with Agile/Scrum best practices — issue discovery, quality gates, sprint management, and scrum master ceremonies.",
      "version": "0.1.0"
    }
  ]
}
```

- [ ] **Step 2: Write root `README.md`**

Create `README.md` at the repo root with:

```markdown
# claude-plugins

A personal Claude Code plugin marketplace.

## Install the full marketplace

Point Claude Code at this repo's root:

```
source: "https://github.com/logikone/claude-plugins"
```

## Install a single plugin

Point Claude Code at the plugin's subdirectory:

| Plugin | Path |
|--------|------|
| jira-workflow | `plugins/jira-workflow/` |

## Add a new plugin

1. Create `plugins/<plugin-name>/` with `.claude-plugin/plugin.json` and components
2. Add an entry to the root `marketplace.json`
```

- [ ] **Step 3: Verify the source pointer**

```bash
cat marketplace.json | jq '{name, source: .plugins[0].source}'
```
Expected:
```json
{
  "name": "claude-plugins",
  "source": "./plugins/jira-workflow"
}
```

- [ ] **Step 4: Commit**

```bash
git add marketplace.json README.md
git commit -m "feat: configure claude-plugins marketplace with jira-workflow plugin"
```

---

### Task 4: Verify plugin integrity

**Goal:** Confirm the restructured plugin is self-consistent — all internal references resolve correctly from `plugins/jira-workflow/` as the root.

**Files:**
- Read: `plugins/jira-workflow/hooks/hooks.json`
- Read: `plugins/jira-workflow/hooks/scripts/*.sh`

**Acceptance Criteria:**
- [ ] All hook commands in `hooks.json` use `$CLAUDE_PLUGIN_ROOT` (no hardcoded paths)
- [ ] `grep -r "Source/jira-workflow" plugins/` finds nothing
- [ ] `grep -r "Source/jira-workflow" plugins/` finds nothing in any `.md`, `.sh`, or `.json` file
- [ ] `git log --oneline -5` shows all 4 expected commits (initial + renames + marketplace update)

**Verify:** `grep -r "Source/jira-workflow\|/Users/dev" plugins/ --include="*.sh" --include="*.json"` → no output

**Steps:**

- [ ] **Step 1: Check for hardcoded paths in hooks**

```bash
grep -r "Source/jira-workflow\|/Users/dev\|~/" plugins/ --include="*.sh" --include="*.json"
```
Expected: no output. If any appear, replace them with `$CLAUDE_PLUGIN_ROOT`-relative references.

- [ ] **Step 2: Confirm all hook commands are portable**

```bash
cat plugins/jira-workflow/hooks/hooks.json | jq '.. | .command? // empty' | grep -v null
```
Expected: all command strings contain `$CLAUDE_PLUGIN_ROOT`, not absolute paths.

- [ ] **Step 3: Review final git log**

```bash
git log --oneline
```
Expected output (most recent first):
```
<hash> feat: configure claude-plugins marketplace with jira-workflow plugin
<hash> refactor: move jira-workflow plugin into plugins/ subdirectory
<hash> docs: add marketplace restructure design spec
<hash> chore: update author info in plugin and marketplace configs
... (earlier commits)
```

- [ ] **Step 4: Confirm repo root is clean**

```bash
ls -1
```
Expected: `.claude-plugin` is gone from root. Root contains only:
```
README.md
docs/
marketplace.json
plugins/
.gitignore
```
