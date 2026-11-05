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
allowed-tools: ["Bash", "Read", "Agent"]
---

# Jira Find Issue

This skill finds the Jira issue most relevant to the current work. The
`jira-context-analyzer` agent reads the git signals (branch name, commit
trailers, modified files) and returns either an issue key or a search query.
This skill keeps the user-facing steps. It passes the agent what only the main
session knows, shows matches in a picker, and offers to create a new issue if
none fit.

## Invocation

```
/jira-workflow:jira-find
/jira-workflow:jira-find "delta processor hardware replacement"
```

An optional plain-text argument narrows the search. If the user gives none, the
agent uses all available context signals.

## Workflow

### 1. Resolve the Project and the Key Pattern

`resolve-project` returns the argument when the user gave one, and
`default_project` otherwise. It exits 2 if the project is not in
`jira_projects`. `key-pattern` prints a regex that matches an issue key in any
configured project:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-config.sh" resolve-project [PROJ-KEY]
bash "${CLAUDE_PLUGIN_ROOT}/scripts/jw-config.sh" key-pattern
```

### 2. Summarize the Conversation

The agent cannot see this session, so write the summary yourself. If the
session discussed work that git does not show yet, write 1–3 sentences. Such
work includes files mentioned but not modified, errors discussed, and a
feature under design. Name the domain, the filenames, the errors, and the
action verbs.

If the session has nothing relevant, pass no summary. The agent ignores the
summary when a branch name or commit trailer yields a key, because those are
authoritative.

### 3. Run the Analyzer

Invoke the `jira-context-analyzer` agent with:

- `free_text`: the user's argument, verbatim. Omit it when the user gave no argument.
- `conversation_summary`: the text from step 2, when you wrote one.
- `project`: the key from step 1. It limits the search to that project.
- `key_pattern`: the regex from step 1. The agent uses it to find keys in the
  branch name and the commit trailers.

The agent returns JSON. Read `primary_key`, `extracted_keys`, `confidence`,
`should_suggest`, `jql_query`, and `reason`. The agent owns the signal
priority, the key extraction, and the JQL. Do not repeat that work here.

If the agent fails or returns no usable JSON, say so, and ask the user for the
issue key or a description. Do not gather the signals inline.

### 4. Act on the Result

- **`primary_key` is set.** The branch name or a commit trailer named an
  issue. Fetch each key in `extracted_keys` with
  `mcp__claude_ai_Atlassian__getJiraIssue`. Skip the search. One key means a
  confirmation. More than one means a picker, and `reason` names the
  ambiguity.
- **`should_suggest` is true.** Call
  `mcp__claude_ai_Atlassian__searchJiraIssuesUsingJql` with `jql_query`, limit
  10 results. Show the matches in a picker.
- **Neither.** `confidence` is `low` or `none`, so the agent found no usable
  signal. Tell the user what `reason` says. Ask for a description, or offer to
  create a new issue.

## Present Results

`AskUserQuestion` is a deferred tool. Before the first call, load its schema
with `ToolSearch` (`ToolSearch({query: "select:AskUserQuestion"})`). Then use
it to present up to 4 top matches:

```
"Which Jira issue matches your current work?"

○  PROJ-1234: Fix payment processor routing (In Progress)
○  PROJ-891: README fixes (Done)
○  PROJ-1067: Add integration test harness (In Review)
○  None of these — create a new issue
+ Other: type a description to search again
```

If you find only one strong match (a branch key or a single commit trailer),
do not show a picker. Confirm instead: "Found PROJ-1234 from branch name.
Associate this issue? (yes / search instead)"

## After Selection

After the user selects an issue:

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
picker. Selecting it creates `$TMPDIR/jira-skip-<session_id>`, and the context
monitor then stays silent in that session only. This skill never creates the
file.

## Reference Files

- **`$CLAUDE_PLUGIN_ROOT/references/helper-scripts.md`** — `jw-config.sh`
  and `jw-cache.sh` contracts, including exit codes
- **`$CLAUDE_PLUGIN_ROOT/references/conventions.md`** — Branch naming,
  commit trailer format, signal priority rules
- **`$CLAUDE_PLUGIN_ROOT/agents/jira-context-analyzer.md`** — The analyzer's
  inputs, JSON output, and confidence levels
