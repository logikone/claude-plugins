---
name: jira-find
description: >
  This skill should be used when the user asks to "find my Jira issue",
  "what ticket am I working on", "find a Jira issue for this work",
  "search for a Jira issue", "which issue relates to what I'm doing",
  or provides a plain-text description of their work and wants a matching
  ticket. Also activates when the context monitor hook detects work in
  progress without a Jira issue association.
version: 0.1.0
argument-hint: "[search text | PROJ-KEY]"
allowed-tools: ["Bash", "Read"]
---

# Jira Find Issue

Identifies the Jira issue most relevant to the current work context using
all available signals: branch name, commit trailers, modified files, and
optional free-text description. Presents matches with a picker; offers to
create a new issue if nothing fits.

## Invocation

```
/jira-workflow:jira-find
/jira-workflow:jira-find "delta processor hardware replacement"
```

An optional plain-text argument narrows the search. If omitted, all
available context signals are used.

## Context Gathering

Gather context in priority order:

### 1. Branch Name (highest confidence)

```bash
git branch --show-current
```

Read `jira_project` from `.jira-workflow.json` at the project root (merged
with `.jira-workflow.local.json` if present). Use it to build the key
pattern (e.g. `DEMO-[0-9]+`). Extract a project key with that pattern. If
found, fetch the issue directly and skip JQL search — the branch name is
authoritative.

### 2. Commit Trailers (high confidence)

```bash
git log origin/main..HEAD --format="%B"
```

Grep for `Jira-Issue: {jira_project}-[0-9]+` in full commit bodies (not
`--oneline` — the trailer lives in the body). Collect all unique keys found.

### 3. Modified Files (medium confidence)

```bash
git diff --name-only HEAD
git diff --cached --name-only
```

Map file paths to likely issue domains. Examples:
- `services/payment-processor/` → search for payment processor or service-related issues
- `apps/queue/` → search for ticket queue UI issues
- `chart/` → search for deployment or Helm-related issues

Build a JQL query from the file path keywords.

### 4. Free-Text Argument (user-provided)

If the user provided a plain-text argument, use it directly as the search
term alongside the other context signals.

## Search

Build a JQL query combining the signals. Read `jira_project` from
`.jira-workflow.json` and substitute below:

```
project = {jira_project}
AND status != Done
AND (
  summary ~ "delta processor"
  OR description ~ "delta processor"
)
ORDER BY updated DESC
```

Call `mcp__claude_ai_Atlassian__searchJiraIssuesUsingJql` with the query,
limit 10 results.

## Present Results

Use `AskUserQuestion` to present up to 4 top matches:

```
"Which Jira issue matches your current work?"

○  PROJ-1234: Fix payment processor routing (In Progress)
○  PROJ-891: payment processor README fixes (Done)
○  PROJ-1067: Add integration test harness (In Review)
○  None of these — create a new issue
+ Other: type a description to search again
```

If only one strong match is found (branch key or single commit trailer),
confirm rather than picker: "Found PROJ-1234 from branch name. Associate
this issue? (yes / search instead)"

## After Selection

Once an issue is selected:

1. Display a brief issue summary (key, summary, status, assignee, sprint).
2. If the branch has no DEMO key in its name, suggest renaming or note the
   association for the session.
3. Offer to run `jira-start` if the issue is not yet In Progress.

## Skip Logic (Context Monitor)

When this skill is invoked by the `UserPromptSubmit` hook (not the user
directly), check for a skip flag first:

```bash
[ -f "$TMPDIR/jira-skip-session" ] && exit 0
```

If the user selects "Skip for now" in the picker, write:
```bash
touch "$TMPDIR/jira-skip-session"
```

This suppresses the hook for the remainder of the session.

## Reference Files

- **`$CLAUDE_PLUGIN_ROOT/references/conventions.md`** — Branch naming,
  commit trailer format, signal priority rules
