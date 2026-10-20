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
argument-hint: "[project-key] [search text | PROJ-KEY]"
allowed-tools: ["Bash", "Read"]
---

# Jira Find Issue

Finds the Jira issue most relevant to the current work.
Uses all available signals: branch name, commit trailers, modified files,
and an optional free-text description.
Shows matches in a picker, and offers to create a new issue if none fit.

## Invocation

```
/jira-workflow:jira-find
/jira-workflow:jira-find "delta processor hardware replacement"
```

An optional plain-text argument narrows the search. If omitted, use all
available context signals.

## Context Gathering

Gather context in this priority order.

### 1. Branch Name (highest confidence)

```bash
git branch --show-current
```

Build a key pattern matching any configured project and extract a key from
the branch name:

```bash
git branch --show-current | grep -oE "$(bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-config.sh" key-pattern)"
```
 If found, fetch the issue directly and skip the JQL search.
The branch name is authoritative.

### 2. Commit Trailers (high confidence)

```bash
# The base branch is derived, never assumed. A repo whose default branch is
# master, develop, or trunk makes an origin/main comparison fail into an empty
# result, so the trailer search would silently find nothing.
base=$(git symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null)
git rev-parse --verify --quiet "$base" >/dev/null 2>&1 || base=origin/main
git log "$base..HEAD" --format="%B"
```

Grep the full commit bodies for a `Jira-Issue:` trailer that matches any
configured project's key pattern. Do not use `--oneline`. The trailer lives
in the body. Collect all unique keys found.

### 3. Modified Files (medium confidence)

```bash
git diff --name-only HEAD
git diff --cached --name-only
```

Map file paths to likely issue domains. Extract directory and file name
components as search terms. Build a JQL query from those path keywords.

### 4. Conversation Summary (when no direct key resolved)

If the session discussed work not yet reflected in git — files mentioned
but not modified, errors discussed, a feature being designed — write a
1–3 sentence summary. Mention the domain, filenames, errors, and action
verbs. Add the summary's noun phrases to the JQL keyword set alongside
file-path keywords and free-text. This is the `conversation_summary` input
the analyzer expects.

Skip this step if a project key was already resolved from the branch or
commit trailers — they are authoritative.

### 5. Free-Text Argument (user-provided)

If the user gave a plain-text argument, use it directly as a search term
alongside the other context signals.

## Search

Build a JQL query combining the signals.

Resolve the target project — `resolve-project` returns the argument if one was
given, otherwise `default_project`, and exits 2 if the project is not in
`jira_projects`:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-config.sh" resolve-project [PROJ-KEY]
```

Substitute below:

```
project = {project}
AND statusCategory != Done
AND (
  summary ~ "delta processor"
  OR description ~ "delta processor"
)
ORDER BY updated DESC
```

`statusCategory != Done` rather than `status != Done`: `statusCategory` is a
built-in three-value field (To Do / In Progress / Done) that every project
has, so terminal statuses under other names — Declined, Won't Do, Rejected —
are excluded too. Filtering on the literal name leaves them surfacing as live
candidates.

Call `mcp__claude_ai_Atlassian__searchJiraIssuesUsingJql` with the query,
limit 10 results.

## Present Results

`AskUserQuestion` is a deferred tool — its schema must be loaded via
`ToolSearch` (`ToolSearch({query: "select:AskUserQuestion"})`) before the
first call. Then use it to present up to 4 top matches:

```
"Which Jira issue matches your current work?"

○  PROJ-1234: Fix payment processor routing (In Progress)
○  PROJ-891: README fixes (Done)
○  PROJ-1067: Add integration test harness (In Review)
○  None of these — create a new issue
+ Other: type a description to search again
```

If only one strong match is found (branch key or a single commit trailer),
confirm instead of showing a picker: "Found PROJ-1234 from branch name.
Associate this issue? (yes / search instead)"

## After Selection

Once an issue is selected:

1. Show a brief issue summary: key, summary, status, assignee, sprint. The
   sprint lives in a custom field, so resolve it with
   `jw-cache.sh sprint-field get <project>` and name it in `fields`. On a miss,
   see "Discovering the sprint field" in
   `$CLAUDE_PLUGIN_ROOT/references/helper-scripts.md`. Show the entry whose
   `state` is `active`.
2. If the branch name has no project key, suggest renaming it or note the
   association for this session.
3. Offer to run `jira-start` if the issue is not yet In Progress.

## Skip Logic (Context Monitor)

The "Skip for now" option belongs to the session-start offer, not to this
picker. Selecting it creates `$TMPDIR/jira-skip-session`, and the context
monitor then stays silent until someone deletes that file. This skill never
creates the file.

## Reference Files

- **`$CLAUDE_PLUGIN_ROOT/references/helper-scripts.md`** — `jw-config.sh`
  and `jw-cache.sh` contracts, including exit codes
- **`$CLAUDE_PLUGIN_ROOT/references/conventions.md`** — Branch naming,
  commit trailer format, signal priority rules
